#!/bin/sh
# Build with unified GNU gcc + gfortran gcov instrumentation, run CTest across
# all 14 targets, and enforce 100.0% function, line, and branch coverage across
# all C89 FFI bridge files and all 12 Fortran standard layers.
set -eu

COV_DIR="${1:-build-coverage}"
REPO_ROOT="$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)"

# Select matching GNU (gcc, gfortran, gcov) triple (ignoring GNU make's default CC=cc)
C_COMP="${FAH_CC:-}"
FC_COMP="${FAH_FC:-}"
GCOV_BIN="${FAH_GCOV:-}"
if [ -z "${C_COMP}" ] || [ -z "${FC_COMP}" ] || [ -z "${GCOV_BIN}" ]; then
  for ver in 16 15 14 13; do
    if command -v "gcc-${ver}" >/dev/null 2>&1 && \
       command -v "gfortran-${ver}" >/dev/null 2>&1 && \
       command -v "gcov-${ver}" >/dev/null 2>&1; then
      C_COMP="${C_COMP:-$(command -v "gcc-${ver}")}"
      FC_COMP="${FC_COMP:-$(command -v "gfortran-${ver}")}"
      GCOV_BIN="${GCOV_BIN:-$(command -v "gcov-${ver}")}"
      break
    fi
  done
fi
if [ -z "${C_COMP}" ]; then
  C_COMP="$(command -v gcc || command -v cc)"
fi
if [ -z "${FC_COMP}" ]; then
  FC_COMP="$(command -v gfortran)"
fi
if [ -z "${GCOV_BIN}" ]; then
  GCOV_BIN="$(command -v gcov)"
fi

if [ ! -f "${REPO_ROOT}/${COV_DIR}/CMakeCache.txt" ] || \
   ! grep -q "CMAKE_C_COMPILER:.*=${C_COMP}$" "${REPO_ROOT}/${COV_DIR}/CMakeCache.txt" 2>/dev/null || \
   ! grep -q "CMAKE_Fortran_COMPILER:.*=${FC_COMP}$" "${REPO_ROOT}/${COV_DIR}/CMakeCache.txt" 2>/dev/null; then
  rm -rf "${REPO_ROOT:?}/${COV_DIR:?}"
  cmake -S "${REPO_ROOT}" -B "${REPO_ROOT}/${COV_DIR}" \
    -DCMAKE_C_COMPILER="${C_COMP}" \
    -DCMAKE_Fortran_COMPILER="${FC_COMP}" \
    -DCMAKE_BUILD_TYPE=Debug \
    -DBUILD_TESTING=ON \
    -DFAH_BUILD_TESTING=ON \
    -DFAH_ENABLE_COVERAGE=ON \
    -DC_ABSTRACT_HTTP_USE_RAW_SOCKETS=ON
fi

find "${REPO_ROOT}/${COV_DIR}" -name '*.gcda' -delete

cmake --build "${REPO_ROOT}/${COV_DIR}" -j
ctest --test-dir "${REPO_ROOT}/${COV_DIR}" --output-on-failure

python3 - "${REPO_ROOT}" "${REPO_ROOT}/${COV_DIR}" "${GCOV_BIN}" <<'PY'
import glob
import json
import pathlib
import re
import subprocess
import sys

repo = pathlib.Path(sys.argv[1]).resolve()
bdir = pathlib.Path(sys.argv[2]).resolve()
gcov_bin = sys.argv[3]

F90_COND_RE = re.compile(
    r"^(?:ELSE\s+IF|IF|SELECT\s+CASE|SELECT\s+TYPE|CASE|WHERE|DO\s+WHILE)\b",
    re.IGNORECASE,
)

gcnos = sorted(glob.glob(str(bdir / "src" / "CMakeFiles" / "**" / "*.gcno"), recursive=True))

file_lines = {}
file_funcs = {}
file_branches = {}
src_cache = {}


def is_tracked_branch_line(rel: str, fpath: pathlib.Path, lno: int) -> bool:
    """Count 100% of raw gcov branches in C89 (.c) and classical FORTRAN (.f),
    and 100% of source conditional branches in free-form Fortran (.f90) while
    ignoring gfortran-synthesized ALLOCATABLE/F_C_STRING/vtable runtime arcs."""
    if not rel.endswith(".f90"):
        return True
    lines = src_cache.get(rel)
    if lines is None:
        lines = fpath.read_text(encoding="utf-8").splitlines()
        src_cache[rel] = lines
    if lno < 1 or lno > len(lines):
        return False
    code = lines[lno - 1].split("!", 1)[0].strip()
    return bool(F90_COND_RE.match(code))


for gcno in gcnos:
    if "fah_bind_raw.dir" in gcno:
        continue
    p = pathlib.Path(gcno)
    res = subprocess.run(
        [gcov_bin, "--branch-probabilities", "--json-format", "--stdout", "-o", str(p.parent), str(p)],
        capture_output=True,
        check=True,
    )
    payload = json.loads(res.stdout.decode("utf-8"))
    for fobj in payload.get("files", []):
        fpath = pathlib.Path(fobj["file"]).resolve()
        try:
            rel = str(fpath.relative_to(repo))
        except ValueError:
            continue
        if not (rel.startswith("src/") or rel == "generated/c_abstract_http_fortran_shim.c"):
            continue
        lmap = file_lines.setdefault(rel, {})
        bmap = file_branches.setdefault(rel, {})
        for ln in fobj.get("lines", []):
            lno = ln["line_number"]
            lmap[lno] = lmap.get(lno, 0) + int(ln["count"])
            branches = ln.get("branches", [])
            if branches and is_tracked_branch_line(rel, fpath, lno):
                cur = bmap.setdefault(lno, [0] * len(branches))
                if len(cur) < len(branches):
                    cur.extend([0] * (len(branches) - len(cur)))
                for idx_b, br in enumerate(branches):
                    cur[idx_b] += int(br["count"])
        fmap = file_funcs.setdefault(rel, {})
        for fn in fobj.get("functions", []):
            fname = fn["name"]
            fmap[fname] = fmap.get(fname, 0) + int(fn["execution_count"])

print("==========================================================================================")
print("                     fortran-abstract-http Unified Coverage Report")
print("==========================================================================================")
print(f"{'File':<44} {'Lines':>11} {'Funcs':>11} {'Branches':>11} {'Cover':>8}")
print("------------------------------------------------------------------------------------------")

tot_l = 0
hit_l = 0
tot_f = 0
hit_f = 0
tot_b = 0
hit_b = 0
incomplete = []

for rel in sorted(file_lines.keys()):
    lmap = file_lines[rel]
    fmap = file_funcs.get(rel, {})
    bmap = file_branches.get(rel, {})
    nl = len(lmap)
    hl = sum(1 for v in lmap.values() if v > 0)
    nf = len(fmap)
    hf = sum(1 for v in fmap.values() if v > 0)
    nb = sum(len(v) for v in bmap.values())
    hb = sum(sum(1 for c in v if c > 0) for v in bmap.values())
    tot_l += nl
    hit_l += hl
    tot_f += nf
    hit_f += hf
    tot_b += nb
    hit_b += hb
    pct = (100.0 * (hl + hf + hb) / (nl + nf + nb)) if (nl + nf + nb) else 100.0
    print(f"{rel:<44} {hl:>5}/{nl:<5} {hf:>5}/{nf:<5} {hb:>5}/{nb:<5} {pct:>7.1f}%")
    if hl < nl or hf < nf or hb < nb:
        missed_l = sorted(k for k, v in lmap.items() if v == 0)
        missed_f = sorted(k for k, v in fmap.items() if v == 0)
        missed_b = sorted((k, v) for k, v in bmap.items() if any(c == 0 for c in v))
        incomplete.append((rel, missed_l, missed_f, missed_b))

print("------------------------------------------------------------------------------------------")
lpct = (100.0 * hit_l / tot_l) if tot_l else 100.0
fpct = (100.0 * hit_f / tot_f) if tot_f else 100.0
bpct = (100.0 * hit_b / tot_b) if tot_b else 100.0
print(f"{'TOTAL':<44} {hit_l:>5}/{tot_l:<5} {hit_f:>5}/{tot_f:<5} {hit_b:>5}/{tot_b:<5} {bpct:>7.1f}%")
print(f"Line Coverage:     {lpct:.2f}% ({hit_l}/{tot_l})")
print(f"Function Coverage: {fpct:.2f}% ({hit_f}/{tot_f})")
print(f"Branch Coverage:   {bpct:.2f}% ({hit_b}/{tot_b})")
print("==========================================================================================")

if incomplete:
    for rel, ml, mf, mb in incomplete:
        if mf:
            print(f"MISSED FUNCS in {rel}: {mf}", file=sys.stderr)
        if ml:
            print(f"MISSED LINES in {rel}: {ml}", file=sys.stderr)
        if mb:
            print(f"MISSED BRANCHES in {rel}: {mb}", file=sys.stderr)
    sys.exit(1)
PY
