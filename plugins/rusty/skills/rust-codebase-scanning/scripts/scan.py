#!/usr/bin/env python3
"""
scan.py — rust-codebase-scanning style profiler.

Usage:
    python3 scan.py [--root DIR] [--output FILE] [--session-id ID]

Requires Python 3.11+ (stdlib tomllib) or `pip install tomli` for older runtimes.
"""
import argparse, datetime, json, os, re, sys
from pathlib import Path

try:
    import tomllib
except ImportError:
    try:
        import tomli as tomllib  # type: ignore[no-redef]
    except ImportError:
        print("ERROR: needs Python 3.11+ or: pip install tomli", file=sys.stderr); sys.exit(2)


# ── helpers ──────────────────────────────────────────────────────────────────

def rs_files(root: Path) -> list[Path]:
    src = root / "src"
    return list(src.rglob("*.rs")) if src.is_dir() else []

def grep_count(pattern: str, files: list[Path]) -> int:
    rx = re.compile(pattern)
    return sum(
        sum(1 for ln in p.read_text(errors="replace").splitlines() if rx.search(ln))
        for p in files if p.exists()
    )

def ver_str(v) -> str:
    if isinstance(v, str): return v.lstrip("^~= ")
    if isinstance(v, dict): return v.get("version", "").lstrip("^~= ")
    return ""

def dep_ver(cargo: dict, crate: str) -> str:
    for s in ("dependencies", "dev-dependencies"):
        v = ver_str(cargo.get(s, {}).get(crate, ""))
        if v: return v
    v = ver_str(cargo.get("workspace", {}).get("dependencies", {}).get(crate, ""))
    return v or "not detected"

def dep_present(cargo: dict, crate: str) -> bool:
    for s in ("dependencies", "dev-dependencies"):
        if crate in cargo.get(s, {}): return True
    return crate in cargo.get("workspace", {}).get("dependencies", {})

def first_match(pattern: str, files: list[Path]) -> str | None:
    rx = re.compile(pattern)
    for p in files:
        try:
            for ln in p.read_text(errors="replace").splitlines():
                if rx.search(ln): return ln.strip()
        except OSError: pass
    return None


# ── detectors ────────────────────────────────────────────────────────────────

def detect_layout(cargo: dict) -> str:
    if "workspace" in cargo:
        members = cargo["workspace"].get("members", [])
        return f"workspace (members: {members})"
    return "single-crate"

def detect_features(cargo: dict) -> tuple[list, list]:
    f = cargo.get("features", {})
    def tol(v): return [str(x) for x in v] if isinstance(v, list) else ([v] if v else [])
    return tol(f.get("ssr", [])), tol(f.get("hydrate", []))

def detect_leptos_meta(cargo: dict) -> dict:
    m = (cargo.get("package", {}).get("metadata", {}).get("leptos")
         or cargo.get("workspace", {}).get("metadata", {}).get("leptos", {}))
    if isinstance(m, list) and m: m = m[0]
    if not isinstance(m, dict): m = {}
    return {"output_name": m.get("output-name", "not detected"),
            "site_addr": m.get("site-addr", "not detected")}

def detect_app_error(root: Path, rs: list[Path]) -> dict:
    rx = re.compile(r"enum\s+(AppError|DbError|ServerError|DomainError)")
    for p in rs:
        try:
            t = p.read_text(errors="replace")
            if rx.search(t):
                variants = re.findall(r"^\s{4,}([A-Z][A-Za-z0-9]+)\s*[{(,]", t, re.M)
                return {"path": str(p.relative_to(root)), "variants": variants[:8],
                        "from_server_fn": "FromServerFnError" in t}
        except OSError: pass
    return {"path": None, "variants": [], "from_server_fn": False}

def detect_server_fn(rs: list[Path]) -> dict:
    for p in rs:
        try:
            t = p.read_text(errors="replace")
            if "#[server]" not in t: continue
            enc = re.search(r'encoding\s*=\s*"([^"]+)"', t)
            return {"encoding": enc.group(1) if enc else "PostUrl"}
        except OSError: pass
    return {"encoding": "PostUrl"}

def detect_repo_style(root: Path) -> bool:
    db = root / "src" / "db"
    if not db.is_dir(): return False
    for p in db.rglob("*.rs"):
        try:
            t = p.read_text(errors="replace")
            if re.search(r"impl\s+.*Executor\b|where\s+.*Executor\b|E:\s*Executor\b", t):
                return True
        except OSError: pass
    return False

def detect_migration(root: Path) -> dict:
    d = root / "migrations"
    if not d.is_dir(): return {"naming": "not detected", "latest_ts": None, "count": 0}
    files = sorted(d.glob("*.sql"))
    ts_rx = re.compile(r"^(\d{14})_")
    valid = [f for f in files if ts_rx.match(f.name)]
    naming = "timestamp_snake" if valid else ("custom" if files else "not detected")
    latest = ts_rx.match(valid[-1].name).group(1) if valid else None
    return {"naming": naming, "latest_ts": latest, "count": len(files)}

def detect_msrv(cargo: dict, root: Path) -> str:
    rv = cargo.get("package", {}).get("rust-version")
    if rv: return str(rv)
    for name in ("rust-toolchain.toml", "rust-toolchain"):
        p = root / name
        if p.exists():
            m = re.search(r'channel\s*=\s*"([^"]+)"', p.read_text(errors="replace"))
            if m: return m.group(1)
    return "not set"

def detect_css(root: Path, cargo: dict) -> str:
    if (root / "tailwind.config.js").exists() or (root / "tailwind.config.ts").exists():
        return "tailwind"
    m = (cargo.get("package", {}).get("metadata", {}).get("leptos")
         or cargo.get("workspace", {}).get("metadata", {}).get("leptos", {}))
    if isinstance(m, list) and m: m = m[0]
    if isinstance(m, dict):
        sf = m.get("style-file", "")
        if sf.endswith((".scss", ".sass")): return "scss"
        if sf.endswith(".css"): return "css"
    return "none"

def detect_signal(rs: list[Path]) -> str:
    for p in rs:
        try:
            t = p.read_text(errors="replace")
            if "RwSignal::new(" in t or "create_rw_signal(" in t: return "RwSignal::new"
            if re.search(r"let\s*\(.*\)\s*=\s*signal\(", t): return "let (r,w) = signal(T)"
        except OSError: pass
    return "not detected"


# ── main ─────────────────────────────────────────────────────────────────────

def scan(root: Path) -> dict:
    cargo_path = root / "Cargo.toml"
    if not cargo_path.exists():
        print(f"ERROR: Cargo.toml not found at {cargo_path}", file=sys.stderr); sys.exit(1)
    try:
        cargo = tomllib.load(cargo_path.open("rb"))
    except Exception as e:
        print(f"ERROR: Cargo.toml parse failed: {e}", file=sys.stderr); sys.exit(1)

    rs = rs_files(root)
    feat_ssr, feat_hydrate = detect_features(cargo)
    lm = detect_leptos_meta(cargo)
    ae = detect_app_error(root, rs)
    mig = detect_migration(root)
    sf = detect_server_fn(rs)

    warnings = []
    if not feat_ssr: warnings.append("ssr feature missing from [features]")
    if not feat_hydrate: warnings.append("hydrate feature missing from [features]")
    if not (root / ".sqlx").is_dir(): warnings.append("no .sqlx/ cache — run: cargo sqlx prepare --workspace")

    profile = {
        "crate_layout": detect_layout(cargo),
        "leptos_version": dep_ver(cargo, "leptos"),
        "axum_version": dep_ver(cargo, "axum"),
        "sqlx_version": dep_ver(cargo, "sqlx"),
        "sqlx_offline_cache": (root / ".sqlx").is_dir(),
        "sqlx_toml": (root / "sqlx.toml").exists(),
        "features_ssr": feat_ssr,
        "features_hydrate": feat_hydrate,
        "app_error_path": ae["path"],
        "app_error_variants": ae["variants"],
        "app_error_from_server_fn": ae["from_server_fn"],
        "server_fn_encoding": sf["encoding"],
        "component_count": grep_count(r"#\[component\]", rs),
        "island_count": grep_count(r"#\[island\]", rs),
        "signal_pattern": detect_signal(rs),
        "repo_generic_executor": detect_repo_style(root),
        "auth_crate": ("tower-sessions + axum-login"
                       if dep_present(cargo, "tower-sessions") or dep_present(cargo, "axum-login")
                       else None),
        "jobs_crate": ("apalis" if dep_present(cargo, "apalis") else None),
        "css_strategy": detect_css(root, cargo),
        "msrv": detect_msrv(cargo, root),
        "cargo_leptos_output_name": lm["output_name"],
        "cargo_leptos_site_addr": lm["site_addr"],
        "migration_naming": mig["naming"],
        "latest_migration_ts": mig["latest_ts"],
        "migration_count": mig["count"],
        "warnings": warnings,
    }
    return profile


def main() -> None:
    p = argparse.ArgumentParser(description="Scan project and emit JSON style profile.")
    p.add_argument("--root", default=".", help="Project root (default: .)")
    p.add_argument("--output", default=None, help="Output JSON path")
    p.add_argument("--session-id", default="default", help="Session ID for default filename")
    args = p.parse_args()

    root = Path(args.root).resolve()
    profile = scan(root)
    warnings = profile.pop("warnings", [])

    out_data = {
        "session_id": args.session_id,
        "scanned_at": datetime.datetime.now(datetime.timezone.utc).isoformat(),
        "project_root": str(root),
        "style_profile": profile,
        "warnings": warnings,
    }

    if args.output:
        out_path = Path(args.output)
    else:
        plugin_data = os.environ.get("CLAUDE_PLUGIN_DATA", "/tmp")
        out_path = Path(plugin_data) / f"scan-{args.session_id}.json"

    out_path.parent.mkdir(parents=True, exist_ok=True)
    out_path.write_text(json.dumps(out_data, indent=2, default=str))
    print(f"Scan complete. Written to: {out_path}", file=sys.stderr)
    print(json.dumps(out_data, indent=2, default=str))


if __name__ == "__main__":
    main()
