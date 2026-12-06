#!/usr/bin/env bash
# Guard against building or archiving a stale generated Xcode project.
#
# Drel.xcodeproj/ and Pods/ are generated (xcodegen + pod install) and
# git-ignored, so nothing in git notices when they drift away from project.yml,
# Podfile.lock, or the source tree. Two incidents came from that silence:
#
#   * build 182 archived the OLD project: Swift files added after the last
#     `xcodegen generate` were never referenced, so the archive lacked them;
#   * `xcodegen generate` without `pod install` left the project without the
#     CocoaPods integration, and the module-resolution failure was debugged as
#     a code problem.
#
# The gate fails before a build/archive when:
#   (a) Drel.xcodeproj/project.pbxproj is missing;
#   (b) no native target carries a "Check Pods Manifest.lock" build phase
#       (pod install was not run after the last generation);
#   (c) Pods/Manifest.lock is not byte-identical to Podfile.lock;
#   (d) a Sources build phase references a .swift that no longer exists;
#   (e) a .swift that project.yml compiles is referenced by no Sources phase.
#   (f) a Sources build phase compiles a .swift that project.yml no longer
#       lists (an added `excludes`, or a sources entry that was removed).
#
# "Compiled per project.yml" is derived from every target's `sources:` entries
# (`path`, `excludes`, `includes`, `type`, `buildPhase`, `optional`), mirroring
# XcodeGen 2.49: globs match the path relative to the entry, `*` stays inside
# one path component, `**/` spans directories, hidden directories are scanned.
# Anything in `sources:` this parser does not model is reported as a failure
# instead of being ignored, so the gate can never pass by not understanding.
#
# Usage:  bash tools/verify-project-generated.sh
# Env:    DREL_REPO_ROOT  override the repository root (used by the tests)
#         DREL_VERIFY_PROJECT_DEBUG=1  also print both derived file sets
# Exit:   0 = PASS, 1 = FAIL (each problem is printed with a `run:` hint)
# Needs:  bash 3.2+, awk, find, cmp, sort, comm. No Xcode, xcodegen, or CocoaPods.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="${DREL_REPO_ROOT:-$(cd "$SCRIPT_DIR/.." && pwd)}"
cd "$ROOT"

PBXPROJ="Drel.xcodeproj/project.pbxproj"
SPEC="project.yml"
REGEN='run: xcodegen generate && pod install'
PODS='run: pod install'
US=$'\037' # unit separator: field delimiter for the parsers

PROBLEMS=()
problem() { PROBLEMS+=("$1"); }
MAX_LIST=50 # problems listed per kind before "and N more"

# filesystem path of a repo-relative (or absolute) project path
fs_path() {
  if [[ "$1" == /* ]]; then printf '%s' "$1"; else printf '%s' "$ROOT/$1"; fi
}

# report_set <sorted list> <prefix> <suffix>: one problem per line, capped.
report_set() {
  local list="$1" prefix="$2" suffix="$3" n=0 listed=0 path
  while IFS= read -r path; do
    [[ -n "$path" ]] || continue
    n=$((n + 1))
    if [[ "$listed" -lt "$MAX_LIST" ]]; then
      problem "$prefix$path$suffix"
      listed=$((listed + 1))
    fi
  done <<<"$list"
  if [[ "$n" -gt "$listed" ]]; then
    problem "... and $((n - listed)) more: $prefix<path>$suffix"
  fi
}

# ---------------------------------------------------------------------------
# project.yml -> one record per `sources:` entry
# ---------------------------------------------------------------------------
read -r -d '' AWK_YML <<'AWK' || true
function fail(msg) { printf "E\037project.yml:%d: %s\n", NR, msg; EXIT = 2 }
function trim(s) { sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); return s }
function strip_comment(line,    n, i, c, q, out) {
  n = length(line); q = ""; out = ""
  for (i = 1; i <= n; i++) {
    c = substr(line, i, 1)
    if (q != "") {
      out = out c
      if (c == "\\" && q == "\"" && i < n) { out = out substr(line, ++i, 1); continue }
      if (c == q) q = ""
      continue
    }
    if (c == "\"" || c == "'") { q = c; out = out c; continue }
    if (c == "#") break
    out = out c
  }
  return out
}
function scalar(v) {
  v = trim(v)
  if (length(v) >= 2 && substr(v, 1, 1) == "\"" && substr(v, length(v), 1) == "\"") {
    v = substr(v, 2, length(v) - 2); gsub(/\\\"/, "\"", v); gsub(/\\\\/, "\\", v)
  } else if (length(v) >= 2 && substr(v, 1, 1) == "'" && substr(v, length(v), 1) == "'") {
    v = substr(v, 2, length(v) - 2); gsub(/''/, "'", v)
  }
  return v
}
# "key: value" -> K[1] / V[1]; returns 0 when the line has no colon
function split_kv(s, K, V,    p) {
  p = index(s, ":")
  if (p == 0) { K[1] = trim(s); V[1] = ""; return 0 }
  K[1] = trim(substr(s, 1, p - 1)); V[1] = trim(substr(s, p + 1))
  return 1
}
function flow_list(v, arr,    body, n, i) {
  body = substr(v, 2, length(v) - 2)
  n = split(body, arr, ",")
  for (i = 1; i <= n; i++) arr[i] = scalar(arr[i])
  while (n > 0 && arr[n] == "") n--
  return n
}
function new_entry() {
  e_path = ""; e_optional = 0; e_contrib = 1; e_nex = 0; e_ninc = 0; pending = 1
}
function emit_entry(    ex, inc, i) {
  if (!pending) return
  pending = 0
  if (e_path == "") { fail("a sources entry of target \"" target "\" has no path"); return }
  ex = ""; for (i = 1; i <= e_nex; i++) ex = ex (i > 1 ? LS : "") e_ex[i]
  inc = ""; for (i = 1; i <= e_ninc; i++) inc = inc (i > 1 ? LS : "") e_inc[i]
  printf "T\037%s\037%s\037%d\037%s\037%s\037%d\n", target, e_path, e_optional, ex, inc, e_contrib
}
# `path: X`, `excludes: [...]` or any other key of a sources entry
function apply_key(s,    k, v, n, i, arr) {
  split_kv(s, kv, vv); k = kv[1]; v = vv[1]
  if (k == "path") { e_path = scalar(v); if (v == "") fail("sources entry with an empty path in target \"" target "\""); return }
  if (k == "excludes" || k == "includes") {
    if (v == "") { list_key = k; t5 = -1; state = "LIST"; return }
    if (substr(v, 1, 1) != "[") { fail("`" k ":` must be a list"); return }
    n = flow_list(v, arr)
    if (k == "excludes") for (i = 1; i <= n; i++) e_ex[++e_nex] = arr[i]
    else for (i = 1; i <= n; i++) e_inc[++e_ninc] = arr[i]
    return
  }
  if (k == "optional") { e_optional = (scalar(v) == "true") ? 1 : 0; return }
  if (k == "type") {
    if (scalar(v) == "folder") e_contrib = 0
    else if (scalar(v) != "group" && scalar(v) != "file") fail("unsupported source type \"" scalar(v) "\" in target \"" target "\"")
    return
  }
  if (k == "buildPhase") {
    if (scalar(v) != "sources") e_contrib = 0
    return
  }
  if (k == "name" || k == "compilerFlags" || k == "headerVisibility" || k == "createIntermediateGroups") return
  fail("the guard does not model sources key \"" k "\" (target \"" target "\"); extend tools/verify-project-generated.sh")
}

BEGIN { state = "TOP"; t1 = t2 = t3 = t4 = t5 = -1; saw_targets = 0; EXIT = 0; LS = sprintf("%c", 30) }
{
  if ($0 ~ /^\t/) { fail("tab indentation is not valid YAML"); next }
  line = strip_comment($0)
  match(line, /^ */)
  indent = RLENGTH
  content = substr(line, indent + 1)
  sub(/[ \t\r]+$/, "", content)
  if (content == "") next
  done = 0
  while (!done) {
    if (state == "TOP") {
      if (indent == 0 && content == "targets:") { state = "TARGETS"; t1 = -1; saw_targets = 1; break }
      if (indent == 0 && content ~ /^targets:[ \t]*[^ \t]/) fail("inline `targets:` collections are not supported")
      break
    }
    if (state == "TARGETS") {
      if (indent <= 0) { state = "TOP"; continue }
      if (t1 < 0) t1 = indent
      if (indent != t1) { fail("expected a target name at this indentation, got: " content); break }
      if (content !~ /^[^ \t#]+:$/ || content ~ /^- /) fail("expected a target name, got: " content)
      target = substr(content, 1, length(content) - 1)
      t2 = -1; state = "TARGET"; break
    }
    if (state == "TARGET") {
      if (indent <= t1) { state = "TARGETS"; continue }
      if (t2 < 0) t2 = indent
      if (indent > t2) break               # nested block of another property
      if (indent < t2) fail("inconsistent indentation under target \"" target "\"")
      split_kv(content, kv, vv)
      if (kv[1] == "sources") {
        if (vv[1] != "") fail("`sources:` must be a block list (target \"" target "\")")
        state = "SOURCES"; t3 = -1; break
      }
      break
    }
    if (state == "SOURCES") {
      if (indent <= t2) { emit_entry(); state = "TARGET"; continue }
      if (t3 < 0) t3 = indent
      if (indent != t3) fail("unexpected indentation under sources of target \"" target "\": " content)
      if (content !~ /^-[ \t]/) fail("expected a sources list item, got: " content)
      item = trim(substr(content, 2))
      new_entry()
      if (split_kv(item, kv, vv) && kv[1] ~ /^[A-Za-z][A-Za-z0-9]*$/ && vv[1] != "") {
        apply_key(item)
        t4 = -1; state = "ITEM"
      } else {
        e_path = scalar(item)              # `- path/to/source`
        emit_entry()
      }
      break
    }
    if (state == "ITEM") {
      if (indent <= t2) { emit_entry(); state = "TARGET"; continue }
      if (indent <= t3) { emit_entry(); state = "SOURCES"; continue }
      if (t4 < 0) t4 = indent
      if (indent != t4) fail("unexpected indentation in a sources entry of target \"" target "\": " content)
      apply_key(content)
      break
    }
    if (state == "LIST") {
      if (indent <= t4) { state = "ITEM"; continue }
      if (t5 < 0) t5 = indent
      if (indent != t5) fail("unexpected indentation in " list_key " of target " target)
      if (content !~ /^-[ \t]/) fail("expected a list item in `" list_key "`, got: " content)
      v = scalar(trim(substr(content, 2)))
      if (list_key == "excludes") e_ex[++e_nex] = v
      else e_inc[++e_ninc] = v
      break
    }
    fail("internal: unknown parser state " state)
    break
  }
}
END {
  if (!saw_targets) fail("no top-level `targets:` block")
  if (state == "ITEM" || state == "LIST" || (state == "SOURCES" && pending)) emit_entry()
  if (EXIT) exit EXIT
}
AWK

# ---------------------------------------------------------------------------
# project.pbxproj -> records about Sources phases and script phases
# ---------------------------------------------------------------------------
read -r -d '' AWK_PBXPROJ <<'AWK' || true
function strip_comments(s,    a, r, b) {
  while ((a = index(s, "/*")) > 0) {
    r = substr(s, a + 2)
    b = index(r, "*/")
    if (b == 0) return substr(s, 1, a - 1)
    s = substr(s, 1, a - 1) " " substr(r, b + 2)
  }
  return s
}
# net brace delta of a line, ignoring braces inside quoted strings
function brace_delta(line,    n, i, c, inq, esc, d) {
  if (line !~ /["{}]/) return 0
  n = length(line); inq = 0; esc = 0; d = 0
  for (i = 1; i <= n; i++) {
    c = substr(line, i, 1)
    if (inq) {
      if (esc) esc = 0
      else if (c == "\\") esc = 1
      else if (c == "\"") inq = 0
    } else if (c == "\"") inq = 1
    else if (c == "{") d++
    else if (c == "}") d--
  }
  return d
}
function unescape(s,    out, n, i, c) {
  out = ""; n = length(s); i = 1
  while (i <= n) {
    c = substr(s, i, 1)
    if (c == "\\" && i < n) {
      i++; c = substr(s, i, 1)
      if (c == "n") out = out "\n"
      else if (c == "t") out = out "\t"
      else if (c == "r") out = out "\r"
      else if (c == "\"" || c == "\\") out = out c
      else out = out "\\" c        # \Uxxxx etc.: kept verbatim so it cannot silently match
    } else out = out c
    i++
  }
  return out
}
function normalize(p,    n, i, seg, out, sp, parts, stk) {
  n = split(p, parts, "/"); sp = 0
  for (i = 1; i <= n; i++) {
    seg = parts[i]
    if (seg == "" || seg == ".") continue
    if (seg == "..") { if (sp > 0 && stk[sp] != "..") sp--; else stk[++sp] = ".."; continue }
    stk[++sp] = seg
  }
  out = ""
  for (i = 1; i <= sp; i++) out = out (i > 1 ? "/" : "") stk[i]
  if (substr(p, 1, 1) == "/") out = "/" out
  return out
}
# store "key = value;" pairs of an object body in V[id, key]
function store_pairs(id, body,    len, p, c, q, key, val, depth, inq, esc) {
  len = length(body); p = 1
  while (p <= len) {
    c = substr(body, p, 1)
    if (c == " " || c == "\t" || c == ";" || c == "\n") { p++; continue }
    q = index(substr(body, p), "=")
    if (q == 0) break
    key = substr(body, p, q - 1); gsub(/[ \t\n]+$/, "", key); p += q
    while (p <= len && substr(body, p, 1) == " ") p++
    c = substr(body, p, 1); val = ""
    if (c == "\"") {
      p++
      while (p <= len) {
        c = substr(body, p, 1)
        if (c == "\\") { val = val substr(body, p, 2); p += 2; continue }
        if (c == "\"") { p++; break }
        val = val c; p++
      }
      val = unescape(val)
    } else if (c == "(" || c == "{") {
      depth = 0; inq = 0; esc = 0
      while (p <= len) {
        c = substr(body, p, 1)
        if (inq) {
          if (esc) esc = 0
          else if (c == "\\") esc = 1
          else if (c == "\"") inq = 0
        } else if (c == "\"") inq = 1
        else if (c == "(" || c == "{") depth++
        else if (c == ")" || c == "}") { depth--; if (depth == 0) { p++; break } }
        val = val c; p++
      }
    } else {
      while (p <= len) {
        c = substr(body, p, 1)
        if (c == ";" || c == " " || c == "\t" || c == "\n") break
        val = val c; p++
      }
    }
    if (!((id, key) in V)) V[id, key] = val
    if (key == "isa") ISA[id] = val
  }
}
function parse_error(msg) { printf "E\037%s\n", msg; EXIT = 2 }
function emit(s,    eq, id, open, last) {
  eq = index(s, "=")
  id = substr(s, 1, eq - 1); gsub(/[ \t]/, "", id)
  if (id !~ /^[0-9A-Fa-f]+$/ || (length(id) != 24 && length(id) != 32)) { parse_error("unexpected object id \"" id "\""); return }
  open = index(s, "{")
  last = length(s); while (last > 0 && substr(s, last, 1) != "}") last--
  NOBJ++; IDS[NOBJ] = id
  store_pairs(id, substr(s, open + 1, last - open - 1))
}
# on-disk path of a file reference, relative to the repo root
function resolve(ref, main,    p, st, g, seg, guard) {
  p = V[ref, "path"]; st = V[ref, "sourceTree"]
  if (st == "BUILT_PRODUCTS_DIR" || st == "SDKROOT" || st == "DEVELOPER_DIR" || st == "PODS_ROOT") return ""
  if (p == "") return ""
  if (st == "<absolute>" || st == "SOURCE_ROOT") return p
  if (st != "" && st != "<group>") return ""
  g = PARENT[ref]; guard = 0
  while (g != "" && g != main && guard++ < 200) {
    seg = V[g, "path"]
    if (seg != "") p = seg "/" p
    g = PARENT[g]
  }
  return p
}
# object ids listed in "( a, b, c )" valued keys such as children/files/buildPhases.
# Comments normally separate the id from its comma; a comment-free pbxproj does
# not, so the comma is a separator too.
function ids_of(id, key, arr,    n, i, m, raw) {
  if (!((id, key) in V)) return 0
  n = split(V[id, key], raw, /[ \t\n,]+/)
  m = 0
  for (i = 1; i <= n; i++) {
    if (raw[i] != "") arr[++m] = raw[i]
  }
  return m
}
BEGIN { depth = 0; NOBJ = 0; EXIT = 0 }
{
  line = $0
  sub(/\r$/, "", line)
  line = strip_comments(line)
  sub(/^[ \t]+/, "", line)
  sub(/[ \t]+$/, "", line)
  if (line == "") next
  if (depth > 0) {
    acc = acc " " line
    depth += brace_delta(line)
    if (depth < 0) { parse_error("unbalanced braces in " FILENAME); depth = 0 }
    else if (depth == 0) emit(acc)
    next
  }
  if (line ~ /^[0-9A-Fa-f]+[ \t]*=[ \t]*\{/) {
    acc = line
    depth = brace_delta(line)
    if (depth == 0) emit(acc)
  }
}
END {
  if (depth > 0) parse_error("unterminated object at end of " FILENAME)
  main = ""
  for (i = 1; i <= NOBJ; i++) {
    id = IDS[i]; isa = ISA[id]
    if (isa == "PBXProject") main = V[id, "mainGroup"]
    if (isa != "PBXGroup" && isa != "PBXVariantGroup") continue
    st = V[id, "sourceTree"]
    if (st != "" && st != "<group>") parse_error("unsupported sourceTree \"" st "\" on group " id)
    n = ids_of(id, "children", arr)
    for (k = 1; k <= n; k++) {
      child = arr[k]
      if (child !~ /^[0-9A-Fa-f]+$/) continue
      if (child in PARENT) parse_error("object " child " is listed under two groups")
      PARENT[child] = id
    }
  }
  if (main == "") parse_error("PBXProject.mainGroup not found")
  for (i = 1; i <= NOBJ; i++) {
    id = IDS[i]
    if (ISA[id] != "PBXNativeTarget") continue
    tname = V[id, "name"]; if (tname == "") tname = V[id, "productName"]; if (tname == "") tname = id
    ntargets++
    n = ids_of(id, "buildPhases", arr)
    for (k = 1; k <= n; k++) {
      ph = arr[k]
      if (ph !~ /^[0-9A-Fa-f]+$/) continue
      if (!(ph in ISA)) { parse_error("build phase " ph " of target " tname " not found"); continue }
      if (ISA[ph] == "PBXSourcesBuildPhase") {
        m = ids_of(ph, "files", arr2)
        for (j = 1; j <= m; j++) {
          bf = arr2[j]
          if (bf !~ /^[0-9A-Fa-f]+$/) continue
          if (!(bf in ISA) || ISA[bf] != "PBXBuildFile") { parse_error("Sources entry " bf " is not a PBXBuildFile"); continue }
          ref = V[bf, "fileRef"]
          if (ref !~ /^[0-9A-Fa-f]+$/) { parse_error("PBXBuildFile " bf " has no fileRef"); continue }
          p = resolve(ref, main)
          if (p == "") { print "U\037" tname "\037" ref; continue }
          if (tolower(p) ~ /\.swift$/) { print "S\037" tname "\037" normalize(p); nswift++ }
        }
      } else if (ISA[ph] == "PBXShellScriptBuildPhase") {
        ss = V[ph, "shellScript"]
        flag = (ss ~ /Manifest\.lock/ && ss ~ /Podfile\.lock/) ? 1 : 0
        print "P\037" V[ph, "name"] "\037" flag
      }
    }
  }
  print "C\037" ntargets + 0 "\037" nswift + 0
  if (EXIT) exit EXIT
}
AWK

# applies `excludes` / `includes` globs (XcodeGen semantics) and normalizes.
# Every input record is classified so the caller can prove none was lost:
#   K <path>  compiled per project.yml
#   X <path>  excluded / not included
#   B <line>  malformed record
read -r -d '' AWK_EXPECTED <<'AWK' || true
function quote_re(c) { if (c ~ /[.^$(){}|+]/) return "\\" c; return c }
function glob_to_re(g,    out, n, i, c, d, cls) {
  out = "^"; n = length(g)
  for (i = 1; i <= n; i++) {
    c = substr(g, i, 1)
    if (c == "*") {
      if (i < n && substr(g, i + 1, 1) == "*") {
        i++
        if (i < n && substr(g, i + 1, 1) == "/") { out = out "(.*/)?"; i++ }
        else out = out ".*"
      } else out = out "[^/]*"
      continue
    }
    if (c == "?") { out = out "[^/]"; continue }
    if (c == "\\") { if (i < n) { i++; out = out quote_re(substr(g, i, 1)) } else out = out "\\\\"; continue }
    if (c == "[") {
      d = index(substr(g, i + 1), "]")
      if (d > 0) {
        cls = substr(g, i, d + 1); sub(/^\[!/, "[^", cls)
        out = out cls; i += d; continue
      }
    }
    out = out quote_re(c)
  }
  return out "$"
}
function listed(list, rel,    n, i, arr) {
  n = split(list, arr, LS)
  for (i = 1; i <= n; i++) if (arr[i] != "" && rel ~ glob_to_re(arr[i])) return 1
  return 0
}
function normalize(p,    n, i, seg, out, sp, parts, stk) {
  n = split(p, parts, "/"); sp = 0
  for (i = 1; i <= n; i++) {
    seg = parts[i]
    if (seg == "" || seg == ".") continue
    if (seg == "..") { if (sp > 0 && stk[sp] != "..") sp--; else stk[++sp] = ".."; continue }
    stk[++sp] = seg
  }
  out = ""
  for (i = 1; i <= sp; i++) out = out (i > 1 ? "/" : "") stk[i]
  if (substr(p, 1, 1) == "/") out = "/" out
  return out
}
BEGIN { LS = sprintf("%c", 30) }
{
  if (NF == 0) next
  # exactly base / relative path / excludes / includes; more means two records glued together
  if (NF != 4) { print "B\037" $0; next }
  keep = 1
  if (listed($3, $2)) keep = 0
  if (keep && $4 != "" && !listed($4, $2)) keep = 0
  if (keep) print "K\037" normalize($1 "/" $2)
  else print "X\037" normalize($1 "/" $2)
}
AWK

# ---------------------------------------------------------------------------
# (a) the generated project exists
# ---------------------------------------------------------------------------
echo "verify-project-generated: root=$ROOT"
PROJECT_STATE="ok"
if [[ ! -f "$PBXPROJ" ]]; then
  problem "$PBXPROJ is missing -- $REGEN"
  PROJECT_STATE="missing"
fi
SPEC_STATE="ok"
if [[ ! -f "$SPEC" ]]; then
  problem "$SPEC is missing -- the project spec is the source of truth"
  SPEC_STATE="missing"
fi

# ---------------------------------------------------------------------------
# (c) Pods/Manifest.lock is byte-identical to Podfile.lock
# ---------------------------------------------------------------------------
if [[ ! -f Podfile.lock ]]; then
  problem "Podfile.lock is missing -- restore it from git before generating"
elif [[ ! -f Pods/Manifest.lock ]]; then
  problem "Pods/Manifest.lock is missing (pod install was never run here) -- $PODS"
elif ! cmp -s Pods/Manifest.lock Podfile.lock; then
  problem "Pods/Manifest.lock differs from Podfile.lock (Pods are out of date) -- $PODS"
fi

# ---------------------------------------------------------------------------
# (b) + (d) parse the generated project
# ---------------------------------------------------------------------------
REFERENCED=""   # normalized path of every .swift in a Sources phase
N_TARGETS=0
N_SWIFT=0
N_PODS_PHASE=0
if [[ -f "$PBXPROJ" ]]; then
  PBX_RC=0
  PBX_OUT="$(awk "$AWK_PBXPROJ" "$PBXPROJ" 2>&1)" || PBX_RC=$?
  while IFS= read -r line; do
    [[ -n "$line" ]] || continue
    IFS="$US" read -r kind a b <<<"$line"
    case "$kind" in
      S) REFERENCED="${REFERENCED}${a}"$'\t'"${b}"$'\n'; N_SWIFT=$((N_SWIFT + 1)) ;;
      P) if [[ "$a" == *"Check Pods Manifest.lock"* || "$b" == "1" ]]; then N_PODS_PHASE=$((N_PODS_PHASE + 1)); fi ;;
      U) problem "cannot resolve the on-disk path of file reference $b (target \"$a\") -- $REGEN" ;;
      E) problem "cannot parse $PBXPROJ: $a -- $REGEN"; PROJECT_STATE="error" ;;
      C) N_TARGETS="$a" ;;
    esac
  done <<<"$PBX_OUT"
  if [[ "$PBX_RC" -ne 0 ]] && [[ "$PBX_OUT" != *"E$US"* ]]; then
    problem "the pbxproj parser exited with $PBX_RC -- $REGEN"
    PROJECT_STATE="error"
  fi
fi
if [[ "$PROJECT_STATE" == "ok" ]]; then
  # Derived checks only run on a project the parser understood; a broken or
  # missing project would otherwise flood the report with follow-up noise.
  if [[ "$N_PODS_PHASE" -eq 0 ]]; then
    problem "no native target has a \"Check Pods Manifest.lock\" build phase (pod install was not run after xcodegen generate) -- $PODS"
  fi
  if [[ "$N_SWIFT" -eq 0 ]]; then
    problem "no .swift file found in any Sources build phase (parser does not understand this project) -- $REGEN"
    PROJECT_STATE="error"
  fi
fi

# ---------------------------------------------------------------------------
# (e) derive what project.yml compiles, then diff against the project
# ---------------------------------------------------------------------------
EXPECTED_RAW=""
N_ENTRIES=0
SPEC_INCOMPLETE=0 # a listed path is unusable, so the derived set is partial
if [[ -f "$SPEC" ]]; then
  YML_RC=0
  YML_OUT="$(awk "$AWK_YML" "$SPEC" 2>&1)" || YML_RC=$?
  YML_ERRORS=0
  while IFS= read -r line; do
    [[ -n "$line" ]] || continue
    IFS="$US" read -r kind target srcpath optional excludes includes contrib <<<"$line"
    case "$kind" in
      E) problem "cannot parse $SPEC: $target -- fix the spec or extend tools/verify-project-generated.sh"; YML_ERRORS=$((YML_ERRORS + 1)); continue ;;
      T) ;;
      *) problem "cannot parse $SPEC: unexpected output \"$line\""; YML_ERRORS=$((YML_ERRORS + 1)); continue ;;
    esac
    N_ENTRIES=$((N_ENTRIES + 1))
    [[ "$contrib" == "1" ]] || continue
    if [[ ! -e "$srcpath" ]]; then
      if [[ "$optional" != "1" ]]; then
        problem "project.yml target \"$target\" lists a source path that does not exist: $srcpath -- $REGEN"
        SPEC_INCOMPLETE=1
      fi
      continue
    fi
    case "$srcpath" in
      *'*'*|*'?'*|*'['*) problem "unsupported glob in a project.yml source path: $srcpath -- extend tools/verify-project-generated.sh"; SPEC_INCOMPLETE=1; continue ;;
    esac
    base="$srcpath"
    entry_out=""
    if [[ -d "$srcpath" ]]; then
      # Every .swift under the directory is compiled, whatever git knows about it.
      entry_out="$(find -L "$srcpath" -type f -iname '*.swift' | while IFS= read -r f; do
        printf '%s\037%s\037%s\037%s\n' "$base" "${f:${#base}+1}" "$excludes" "$includes"
      done)"
    elif [[ "$(printf '%s' "${srcpath##*.}" | tr '[:upper:]' '[:lower:]')" == "swift" ]]; then
      entry_out="$(printf '%s\037%s\037%s\037%s\n' "$(dirname "$srcpath")" "$(basename "$srcpath")" "$excludes" "$includes")"
    fi
    if [[ -n "$entry_out" ]]; then
      # $(...) strips the trailing newline; restore it so records never glue together.
      EXPECTED_RAW="${EXPECTED_RAW}${entry_out}"$'\n'
    fi
  done <<<"$YML_OUT"
  if [[ "$YML_RC" -ne 0 ]] && [[ "$YML_OUT" != *"E$US"* ]]; then
    problem "the project.yml parser exited with $YML_RC -- $REGEN"
    YML_ERRORS=$((YML_ERRORS + 1))
  fi
  if [[ "$YML_ERRORS" -gt 0 ]]; then
    SPEC_STATE="error"
  fi
  if [[ "$SPEC_STATE" == "ok" && "$N_ENTRIES" -eq 0 ]]; then
    problem "project.yml lists no sources entry (parser does not understand this spec) -- extend tools/verify-project-generated.sh"
    SPEC_STATE="error"
  fi
fi

EXPECTED=""
N_RAW=0
N_EXCLUDED=0
if [[ -n "$EXPECTED_RAW" ]]; then
  CLASSIFIED="$(printf '%s\n' "$EXPECTED_RAW" | awk -F "$US" "$AWK_EXPECTED")"
  EXPECTED="$(printf '%s\n' "$CLASSIFIED" | awk -F "$US" '$1 == "K" { print $2 }' | LC_ALL=C sort -u)"
  N_RAW="$(printf '%s\n' "$EXPECTED_RAW" | awk 'NF { n++ } END { print n + 0 }')"
  read -r N_KEPT N_EXCLUDED N_BAD <<<"$(printf '%s\n' "$CLASSIFIED" | awk -F "$US" '{ c[$1]++ } END { printf "%d %d %d\n", c["K"] + 0, c["X"] + 0, c["B"] + 0 }')"
  if [[ "$N_BAD" -gt 0 ]]; then
    problem "$N_BAD malformed record(s) while deriving the compiled files from $SPEC -- extend tools/verify-project-generated.sh"
  fi
  if [[ "$((N_KEPT + N_EXCLUDED + N_BAD))" -ne "$N_RAW" ]]; then
    # A dropped record would silently remove a file from check (e); refuse to pass.
    problem "internal error: $N_RAW file record(s) from $SPEC produced only $((N_KEPT + N_EXCLUDED + N_BAD)) results -- extend tools/verify-project-generated.sh"
  fi
fi

# (d) every .swift referenced by a Sources phase exists on disk
if [[ "$PROJECT_STATE" == "ok" ]]; then
  while IFS=$'\t' read -r target path; do
    [[ -n "$path" ]] || continue
    if [[ ! -f "$(fs_path "$path")" ]]; then
      problem "Sources phase of target \"$target\" references a file missing on disk: $path -- $REGEN"
    fi
  done <<<"$REFERENCED"
fi

# (e) every .swift compiled per project.yml is referenced by a Sources phase
if [[ "$PROJECT_STATE" == "ok" && "$SPEC_STATE" == "ok" ]]; then
  if [[ -z "$EXPECTED" ]]; then
    problem "no .swift file is compiled per $SPEC (nothing under the listed sources directories) -- extend tools/verify-project-generated.sh"
  else
    REFERENCED_SORTED="$(printf '%s\n' "$REFERENCED" | awk -F '\t' 'NF >= 2 { print $NF }' | LC_ALL=C sort -u)"
    UNREFERENCED="$(comm -23 <(printf '%s\n' "$EXPECTED") <(printf '%s\n' "$REFERENCED_SORTED"))"
    report_set "$UNREFERENCED" "" " is compiled per $SPEC but referenced by no Sources build phase -- $REGEN"

    # (f) the other direction: the spec stopped compiling a file that the
    # generated project still compiles (added `excludes`, removed sources entry).
    # Files missing on disk are already reported by (d); a partial spec would
    # only produce follow-up noise, so that case is skipped.
    if [[ "$SPEC_INCOMPLETE" -eq 0 ]]; then
      NOT_LISTED=""
      while IFS= read -r path; do
        [[ -n "$path" ]] || continue
        [[ -f "$(fs_path "$path")" ]] && NOT_LISTED="${NOT_LISTED}${path}"$'\n'
      done <<<"$(comm -13 <(printf '%s\n' "$EXPECTED") <(printf '%s\n' "$REFERENCED_SORTED"))"
      report_set "$NOT_LISTED" "" " is compiled by a Sources build phase but no longer listed in $SPEC -- $REGEN"
    fi
  fi
fi

# ---------------------------------------------------------------------------
# verdict
# ---------------------------------------------------------------------------
if [[ "${DREL_VERIFY_PROJECT_DEBUG:-0}" == "1" ]]; then
  {
    echo "--- expected (project.yml) ---"; printf '%s\n' "$CLASSIFIED"
    echo "--- referenced (Sources phases) ---"; printf '%s\n' "$REFERENCED"
  } >&2
fi
if [[ "${#PROBLEMS[@]}" -gt 0 ]]; then
  for p in ${PROBLEMS[@]+"${PROBLEMS[@]}"}; do
    printf 'FAIL  %s\n' "$p"
  done
  printf 'FAIL (%d)\n' "${#PROBLEMS[@]}"
  exit 1
fi

printf 'verified %s .swift files in the Sources phases of %s targets; %s sources entries in %s compile %s .swift files (%s excluded), all referenced; Pods manifest in sync\n' \
  "$N_SWIFT" "$N_TARGETS" "$N_ENTRIES" "$SPEC" "$N_RAW" "$N_EXCLUDED"
echo "PASS"
