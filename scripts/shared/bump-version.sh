#!/usr/bin/env bash
set -Eeuo pipefail

# ─────────────────────────────────────────────────────────────
# Universal Version File Bumper
# Supports: package.json, package-lock.json, composer.json,
#           pyproject.toml, project.toml, Cargo.toml,
#           pubspec.yaml/yml, *.csproj, Directory.Build.props,
#           pom.xml, build.gradle/kts, Chart.yaml,
#           deno.json/jsonc, jsr.json, setup.cfg, VERSION,
#           and explicit custom files via --version-files / VERSION_FILES.
# ─────────────────────────────────────────────────────────────

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/shared/shell-helpers.sh
if [[ -f "$SCRIPT_DIR/shell-helpers.sh" ]]; then
  source "$SCRIPT_DIR/shell-helpers.sh"
else
  log() { echo "→ $*" >&2; }
  fail() { echo "::error::$*" >&2; exit 1; }
fi

VERSION="${VERSION:-}"
PROJECT_PATH="${PROJECT_PATH:-.}"
VERSION_FILES="${VERSION_FILES:-}"
LIST_ONLY="${BUMP_LIST_ONLY:-false}"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --version|-v)
      VERSION="${2:-}"
      shift 2
      ;;
    --project-path|-p)
      PROJECT_PATH="${2:-.}"
      shift 2
      ;;
    --version-files|-f)
      VERSION_FILES="${2:-}"
      shift 2
      ;;
    --list-only)
      LIST_ONLY="true"
      shift
      ;;
    --help|-h)
      echo "Usage: bump-version.sh [--version <ver>] [--project-path <path>] [--version-files <csv>] [--list-only]" >&2
      exit 0
      ;;
    *)
      fail "Unknown argument: $1"
      ;;
  esac
done

if [[ "$LIST_ONLY" != "true" && -z "$VERSION" ]]; then
  fail "Target version is required (--version <ver> or VERSION env var)."
fi

# Strip a single leading v or V (e.g. v1.2.3-rc.1 -> 1.2.3-rc.1)
CLEAN_VERSION="${VERSION#v}"
CLEAN_VERSION="${CLEAN_VERSION#V}"

if [[ ! -d "$PROJECT_PATH" ]]; then
  fail "Project path does not exist: $PROJECT_PATH"
fi

PYTHON_BIN=""
if command -v python3 >/dev/null 2>&1 && python3 -c "import sys; sys.exit(0 if sys.version_info[0] >= 3 else 1)" >/dev/null 2>&1; then
  PYTHON_BIN="python3"
elif command -v python >/dev/null 2>&1 && python -c "import sys; sys.exit(0 if sys.version_info[0] >= 3 else 1)" >/dev/null 2>&1; then
  PYTHON_BIN="python"
else
  fail "Python 3 is required by bump-version.sh but was not found in PATH."
fi

log "🔧 Version bumper target: dir='$PROJECT_PATH', version='${CLEAN_VERSION:-<list-only>}', files='${VERSION_FILES:-<auto-detect>}'"

"$PYTHON_BIN" - "$PROJECT_PATH" "$CLEAN_VERSION" "$VERSION_FILES" "$LIST_ONLY" <<'PYEOF'
import glob
import json
import os
import re
import sys

project_path = sys.argv[1]
target_version = sys.argv[2]
version_files_csv = sys.argv[3].strip()
list_only = sys.argv[4].lower() == "true"

IGNORED_DIRS = {"node_modules", "vendor", ".git", "__reusable_actions__"}
AUTO_EXACT_FILES = [
    "package.json",
    "composer.json",
    "pyproject.toml",
    "project.toml",
    "Cargo.toml",
    "pubspec.yaml",
    "pubspec.yml",
    "Directory.Build.props",
    "pom.xml",
    "build.gradle",
    "build.gradle.kts",
    "Chart.yaml",
    "deno.json",
    "deno.jsonc",
    "jsr.json",
    "setup.cfg",
    "VERSION",
]


def log(msg):
    print(f"→ {msg}", file=sys.stderr)


def to_posix_rel(path):
    rel = os.path.relpath(path, project_path)
    return rel.replace("\\", "/")


def read_text(path):
    with open(path, "r", encoding="utf-8") as f:
        return f.read()


def write_text(path, content):
    with open(path, "w", encoding="utf-8", newline="\n") as f:
        f.write(content)


def detect_json_indent(raw):
    m = re.search(r'\n([ \t]+)"', raw)
    if not m:
        return 2
    ws = m.group(1)
    return "\t" if "\t" in ws else len(ws)


def has_csproj_version_tag(raw):
    return bool(re.search(r"<(?:Package)?Version>[^<]*</(?:Package)?Version>", raw))


def discover_auto_files():
    found = []
    seen = set()

    def add(p):
        norm = os.path.normpath(p)
        if norm not in seen and os.path.isfile(norm):
            seen.add(norm)
            found.append(norm)

    for name in AUTO_EXACT_FILES:
        candidate = os.path.join(project_path, name)
        if not os.path.isfile(candidate):
            continue
        if name == "Directory.Build.props":
            if not has_csproj_version_tag(read_text(candidate)):
                continue
        add(candidate)
        if name == "package.json":
            lock_path = os.path.join(project_path, "package-lock.json")
            if os.path.isfile(lock_path):
                add(lock_path)

    for entry in sorted(os.listdir(project_path)):
        if entry in IGNORED_DIRS:
            continue
        if entry.endswith(".csproj"):
            candidate = os.path.join(project_path, entry)
            if os.path.isfile(candidate) and has_csproj_version_tag(read_text(candidate)):
                add(candidate)

    return found


def discover_explicit_files(csv_str):
    found = []
    seen = set()

    def add(p):
        norm = os.path.normpath(p)
        if norm not in seen and os.path.isfile(norm):
            seen.add(norm)
            found.append(norm)

    for raw_item in csv_str.split(","):
        item = raw_item.strip()
        if not item:
            continue
        pattern = os.path.join(project_path, item)
        if any(ch in item for ch in ("*", "?", "[")):
            matches = sorted(glob.glob(pattern, recursive=True))
            matched_any = False
            for m in matches:
                parts = set(to_posix_rel(m).split("/"))
                if parts & IGNORED_DIRS:
                    continue
                if os.path.isfile(m):
                    add(m)
                    matched_any = True
            if not matched_any:
                log(f"⚠️ Version file glob matched nothing: {item}")
        else:
            if os.path.isfile(pattern):
                add(pattern)
                if os.path.basename(pattern) == "package.json":
                    lock_path = os.path.join(os.path.dirname(pattern), "package-lock.json")
                    if os.path.isfile(lock_path):
                        add(lock_path)
            else:
                log(f"⚠️ Explicit version file not found: {item}")

    return found


def bump_package_json(raw, new_ver):
    pattern = r'("version"\s*:\s*")([^"]*)(")'
    updated, count = re.subn(pattern, lambda m: f"{m.group(1)}{new_ver}{m.group(3)}", raw, count=1)
    if count > 0:
        return updated
    try:
        data = json.loads(raw)
    except Exception:
        return raw
    if not isinstance(data, dict):
        return raw
    data["version"] = new_ver
    indent = detect_json_indent(raw)
    trailing_nl = "\n" if raw.endswith("\n") else ""
    return json.dumps(data, indent=indent, ensure_ascii=False) + trailing_nl


def bump_package_lock_json(raw, new_ver):
    try:
        data = json.loads(raw)
    except Exception:
        return raw
    if not isinstance(data, dict):
        return raw
    changed = False
    if data.get("version") != new_ver:
        data["version"] = new_ver
        changed = True
    packages = data.get("packages")
    if isinstance(packages, dict) and isinstance(packages.get(""), dict):
        if packages[""].get("version") != new_ver:
            packages[""]["version"] = new_ver
            changed = True
    if not changed:
        return raw
    indent = detect_json_indent(raw)
    trailing_nl = "\n" if raw.endswith("\n") else ""
    return json.dumps(data, indent=indent, ensure_ascii=False) + trailing_nl


def bump_composer_json(raw, new_ver):
    # First try updating an existing top-level "version" field via JSON parse check
    try:
        data = json.loads(raw)
    except Exception:
        return raw
    if not isinstance(data, dict):
        return raw

    if "version" in data:
        if data["version"] == new_ver:
            return raw
        # Preserve formatting by updating in-place when possible
        lines = raw.splitlines(keepends=True)
        in_top = False
        brace_depth = 0
        for idx, line in enumerate(lines):
            if brace_depth == 1:
                m = re.match(r'^([ \t]*"version"\s*:\s*")([^"]*)(".*)$', line.rstrip("\r\n"))
                if m:
                    eol = "\n" if line.endswith("\n") else ""
                    lines[idx] = f"{m.group(1)}{new_ver}{m.group(3)}{eol}"
                    return "".join(lines)
            brace_depth += line.count("{") - line.count("}")
        # Fallback to json.dumps
        data["version"] = new_ver
        indent = detect_json_indent(raw)
        trailing_nl = "\n" if raw.endswith("\n") else ""
        return json.dumps(data, indent=indent, ensure_ascii=False) + trailing_nl

    # Insert "version" cleanly after "description" or "name", else at top of object
    new_data = {}
    inserted = False
    anchor = "description" if "description" in data else ("name" if "name" in data else None)
    if anchor is None:
        new_data["version"] = new_ver
        inserted = True
    for k, v in data.items():
        new_data[k] = v
        if k == anchor and not inserted:
            new_data["version"] = new_ver
            inserted = True
    if not inserted:
        new_data["version"] = new_ver

    indent = detect_json_indent(raw)
    trailing_nl = "\n" if raw.endswith("\n") else ""
    return json.dumps(new_data, indent=indent, ensure_ascii=False) + trailing_nl


def bump_json_version(raw, new_ver, is_jsonc=False):
    if is_jsonc:
        lines = raw.splitlines(keepends=True)
        brace_depth = 0
        for idx, line in enumerate(lines):
            stripped = line.lstrip()
            if not stripped.startswith("//"):
                if brace_depth == 1:
                    m = re.match(r'^([ \t]*"version"\s*:\s*")([^"]*)(".*)$', line.rstrip("\r\n"))
                    if m:
                        eol = "\n" if line.endswith("\n") else ""
                        lines[idx] = f"{m.group(1)}{new_ver}{m.group(3)}{eol}"
                        return "".join(lines)
                brace_depth += line.count("{") - line.count("}")
        return raw

    try:
        data = json.loads(raw)
    except Exception:
        return raw
    if not isinstance(data, dict) or "version" not in data:
        return raw
    if data["version"] == new_ver:
        return raw
    lines = raw.splitlines(keepends=True)
    brace_depth = 0
    for idx, line in enumerate(lines):
        if brace_depth == 1:
            m = re.match(r'^([ \t]*"version"\s*:\s*")([^"]*)(".*)$', line.rstrip("\r\n"))
            if m:
                eol = "\n" if line.endswith("\n") else ""
                lines[idx] = f"{m.group(1)}{new_ver}{m.group(3)}{eol}"
                return "".join(lines)
        brace_depth += line.count("{") - line.count("}")
    data["version"] = new_ver
    indent = detect_json_indent(raw)
    trailing_nl = "\n" if raw.endswith("\n") else ""
    return json.dumps(data, indent=indent, ensure_ascii=False) + trailing_nl


def bump_toml_sections(raw, new_ver, target_sections, allow_top_level=False):
    lines = raw.splitlines(keepends=True)
    current_section = None
    updated = False
    for idx, line in enumerate(lines):
        stripped = line.strip()
        sec_match = re.match(r"^\[([^\[\]]+)\]\s*(?:#.*)?$", stripped)
        if sec_match:
            current_section = sec_match.group(1).strip()
            continue
        in_target = (current_section in target_sections) or (allow_top_level and current_section is None)
        if in_target:
            eol = "\n" if line.endswith("\n") else ""
            body = line.rstrip("\r\n")
            m = re.match(r'^([ \t]*version[ \t]*=[ \t]*)(["\'])([^"\']*)(\2.*)$', body)
            if m:
                lines[idx] = f"{m.group(1)}{m.group(2)}{new_ver}{m.group(4)}{eol}"
                updated = True
    return "".join(lines) if updated else raw


def bump_pubspec_yaml(raw, new_ver):
    lines = raw.splitlines(keepends=True)
    for idx, line in enumerate(lines):
        eol = "\n" if line.endswith("\n") else ""
        body = line.rstrip("\r\n")
        m = re.match(r'^(version:[ \t]*)(["\']?)([^"\'#\s]+)(\2.*)$', body)
        if m:
            old_val = m.group(3)
            build_suffix = ""
            if "+" in old_val and "+" not in new_ver:
                build_suffix = "+" + old_val.split("+", 1)[1]
            lines[idx] = f"{m.group(1)}{m.group(2)}{new_ver}{build_suffix}{m.group(4)}{eol}"
            return "".join(lines)
    return raw


def bump_chart_yaml(raw, new_ver):
    lines = raw.splitlines(keepends=True)
    for idx, line in enumerate(lines):
        eol = "\n" if line.endswith("\n") else ""
        body = line.rstrip("\r\n")
        m = re.match(r'^(version:[ \t]*)(["\']?)([^"\'#\s]+)(\2.*)$', body)
        if m:
            lines[idx] = f"{m.group(1)}{m.group(2)}{new_ver}{m.group(4)}{eol}"
            return "".join(lines)
    return raw


def bump_csproj(raw, new_ver):
    updated = re.sub(
        r"(<Version>)([^<]*)(</Version>)",
        lambda m: f"{m.group(1)}{new_ver}{m.group(3)}",
        raw,
    )
    updated = re.sub(
        r"(<PackageVersion>)([^<]*)(</PackageVersion>)",
        lambda m: f"{m.group(1)}{new_ver}{m.group(3)}",
        updated,
    )
    return updated


def bump_pom_xml(raw, new_ver):
    # Track XML element depth so only direct child <version> under <project> is updated
    depth = 0
    skip_blocks = {"parent", "dependencies", "dependencyManagement", "build", "plugins", "pluginManagement", "profiles", "reporting", "properties"}
    in_skip = []
    # Tokenize tags while preserving exact text
    tokens = re.split(r"(<!--.*?-->|<\?.*?\?>|<!\[CDATA\[.*?\]\]>|<[^>]+>)", raw, flags=re.DOTALL)
    in_project = False
    i = 0
    out = []
    while i < len(tokens):
        tok = tokens[i]
        if tok.startswith("<!--") or tok.startswith("<?") or tok.startswith("<![CDATA["):
            out.append(tok)
            i += 1
            continue
        if tok.startswith("</"):
            tag_m = re.match(r"</([A-Za-z0-9_:.-]+)\s*>", tok)
            if tag_m:
                tag = tag_m.group(1)
                if in_skip and in_skip[-1] == tag:
                    in_skip.pop()
                if tag == "project" and depth == 1:
                    in_project = False
                if depth > 0:
                    depth -= 1
            out.append(tok)
            i += 1
            continue
        if tok.startswith("<") and not tok.endswith("/>"):
            tag_m = re.match(r"<([A-Za-z0-9_:.-]+)(?:\s[^>]*)?>", tok)
            if tag_m:
                tag = tag_m.group(1)
                if tag == "project" and depth == 0:
                    in_project = True
                    depth += 1
                    out.append(tok)
                    i += 1
                    continue
                if in_project and depth == 1 and not in_skip and tag == "version":
                    # Check if next tokens are <text> and </version>
                    if i + 2 < len(tokens) and tokens[i + 2].startswith("</version"):
                        out.append(tok)
                        out.append(new_ver)
                        out.append(tokens[i + 2])
                        i += 3
                        continue
                if in_project and depth == 1 and tag in skip_blocks:
                    in_skip.append(tag)
                depth += 1
            out.append(tok)
            i += 1
            continue
        out.append(tok)
        i += 1
    return "".join(out)


def bump_gradle(raw, new_ver):
    lines = raw.splitlines(keepends=True)
    brace_depth = 0
    for idx, line in enumerate(lines):
        stripped = line.strip()
        if brace_depth == 0 and not stripped.startswith("//"):
            eol = "\n" if line.endswith("\n") else ""
            body = line.rstrip("\r\n")
            m = re.match(r'^([ \t]*version[ \t]*=[ \t]*)(["\'])([^"\']*)(\2.*)$', body)
            if m:
                lines[idx] = f"{m.group(1)}{m.group(2)}{new_ver}{m.group(4)}{eol}"
                return "".join(lines)
            m2 = re.match(r'^([ \t]*version[ \t]+)(["\'])([^"\']*)(\2.*)$', body)
            if m2:
                lines[idx] = f"{m2.group(1)}{m2.group(2)}{new_ver}{m2.group(4)}{eol}"
                return "".join(lines)
        brace_depth += line.count("{") - line.count("}")
    return raw


def bump_setup_cfg(raw, new_ver):
    lines = raw.splitlines(keepends=True)
    current_section = None
    for idx, line in enumerate(lines):
        stripped = line.strip()
        sec_match = re.match(r"^\[([^\[\]]+)\]\s*(?:#.*)?$", stripped)
        if sec_match:
            current_section = sec_match.group(1).strip()
            continue
        if current_section == "metadata":
            eol = "\n" if line.endswith("\n") else ""
            body = line.rstrip("\r\n")
            m = re.match(r"^([ \t]*version[ \t]*=[ \t]*)(\S+)(.*)$", body)
            if m:
                lines[idx] = f"{m.group(1)}{new_ver}{m.group(3)}{eol}"
                return "".join(lines)
    return raw


def bump_file(path, new_ver, is_explicit=False):
    name = os.path.basename(path)
    raw = read_text(path)

    if name == "package.json":
        return bump_package_json(raw, new_ver)
    if name == "package-lock.json":
        return bump_package_lock_json(raw, new_ver)
    if name == "composer.json":
        return bump_composer_json(raw, new_ver)
    if name == "pyproject.toml":
        return bump_toml_sections(raw, new_ver, {"project", "tool.poetry"})
    if name == "project.toml":
        return bump_toml_sections(raw, new_ver, {"project", "package"}, allow_top_level=True)
    if name == "Cargo.toml":
        return bump_toml_sections(raw, new_ver, {"package"})
    if name in ("pubspec.yaml", "pubspec.yml"):
        return bump_pubspec_yaml(raw, new_ver)
    if name == "Chart.yaml":
        return bump_chart_yaml(raw, new_ver)
    if name.endswith(".csproj") or name == "Directory.Build.props":
        return bump_csproj(raw, new_ver)
    if name == "pom.xml":
        return bump_pom_xml(raw, new_ver)
    if name in ("build.gradle", "build.gradle.kts"):
        return bump_gradle(raw, new_ver)
    if name == "deno.jsonc":
        return bump_json_version(raw, new_ver, is_jsonc=True)
    if name in ("deno.json", "jsr.json", "manifest.json"):
        return bump_json_version(raw, new_ver, is_jsonc=False)
    if name == "setup.cfg":
        return bump_setup_cfg(raw, new_ver)
    if name == "VERSION":
        return f"{new_ver}\n"

    if is_explicit:
        if name.endswith(".json"):
            return bump_json_version(raw, new_ver, is_jsonc=False)
        if name.endswith(".jsonc"):
            return bump_json_version(raw, new_ver, is_jsonc=True)
        if name.endswith(".toml"):
            return bump_toml_sections(raw, new_ver, {"project", "package", "tool.poetry"}, allow_top_level=True)
        if name.endswith((".yaml", ".yml")):
            return bump_chart_yaml(raw, new_ver)
        return f"{new_ver}\n"

    return raw


is_explicit = bool(version_files_csv)
files = discover_explicit_files(version_files_csv) if is_explicit else discover_auto_files()

if list_only:
    for f in files:
        sys.stdout.buffer.write((to_posix_rel(f) + "\n").encode("utf-8"))
    sys.stdout.buffer.flush()
    sys.exit(0)

if not files:
    log("ℹ️ No matching version files found.")
    sys.exit(0)

updated_files = []
for f in files:
    rel = to_posix_rel(f)
    original = read_text(f)
    updated = bump_file(f, target_version, is_explicit=is_explicit)
    if updated != original:
        write_text(f, updated)
        updated_files.append(rel)
        log(f"✅ Updated version in {rel} -> {target_version}")
    else:
        log(f"ℹ️ No change needed in {rel}")

for rel in updated_files:
    sys.stdout.buffer.write((rel + "\n").encode("utf-8"))
sys.stdout.buffer.flush()
PYEOF
