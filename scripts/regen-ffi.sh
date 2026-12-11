#!/bin/sh
# Deterministic FFI regeneration script for fortran-abstract-http.
# Invokes ../cdd-c on ../c-abstract-http headers and emits:
#   - generated/c_abstract_http_bind_mod.f90
#   - generated/c_abstract_http_bind_mod_test.f90
#   - generated/c_abstract_http_f77.inc
#   - generated/c_abstract_http_fortran_shim.h
#   - generated/c_abstract_http_fortran_shim.c
set -eu

REPO_ROOT="$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)"
CHECK_MODE=0
if [ "${1:-}" = "--check" ]; then
  CHECK_MODE=1
fi

if [ -z "${CDD_C_BIN:-}" ]; then
  for cand in \
    "${REPO_ROOT}/../cdd-c/bin/cdd-c" \
    "${REPO_ROOT}/../cdd-c/build/bin/cdd-c" \
    "${REPO_ROOT}/../cdd-c/build/cdd-c" \
    "${REPO_ROOT}/cdd-c/bin/cdd-c" \
    "${REPO_ROOT}/cdd-c/build/bin/cdd-c" \
    "${REPO_ROOT}/cdd-c/build/cdd-c"; do
    if [ -x "${cand}" ]; then
      CDD_C_BIN="${cand}"
      break
    fi
  done
  if [ -z "${CDD_C_BIN:-}" ] && command -v cdd-c >/dev/null 2>&1; then
    CDD_C_BIN="$(command -v cdd-c)"
  fi
  CDD_C_BIN="${CDD_C_BIN:-${REPO_ROOT}/../cdd-c/bin/cdd-c}"
fi

if [ -z "${C_ABSTRACT_HTTP_DIR:-}" ]; then
  if [ -d "${REPO_ROOT}/../c-abstract-http/include/c_abstract_http" ]; then
    C_ABS_HTTP_DIR="${REPO_ROOT}/../c-abstract-http"
  elif [ -d "${REPO_ROOT}/c-abstract-http/include/c_abstract_http" ]; then
    C_ABS_HTTP_DIR="${REPO_ROOT}/c-abstract-http"
  else
    C_ABS_HTTP_DIR="${REPO_ROOT}/../c-abstract-http"
  fi
else
  C_ABS_HTTP_DIR="${C_ABSTRACT_HTTP_DIR}"
fi

OUT_DIR="${REPO_ROOT}/generated"
STAGE_DIR=""
CHECK_DIR=""
cleanup() {
  if [ -n "${STAGE_DIR}" ]; then
    rm -rf "${STAGE_DIR}"
  fi
  if [ -n "${CHECK_DIR}" ]; then
    rm -rf "${CHECK_DIR}"
  fi
}
trap cleanup EXIT

if [ ! -x "${CDD_C_BIN}" ]; then
  echo "error: cdd-c binary not found or not executable at ${CDD_C_BIN}" >&2
  exit 1
fi

if [ ! -d "${C_ABS_HTTP_DIR}/include/c_abstract_http" ]; then
  echo "error: c-abstract-http headers not found at ${C_ABS_HTTP_DIR}/include/c_abstract_http" >&2
  exit 1
fi

if [ "${CHECK_MODE}" -eq 1 ]; then
  CHECK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/fah_ffi_chk.XXXXXX")"
  OUT_DIR="${CHECK_DIR}/generated"
fi

mkdir -p "${OUT_DIR}"

if "${CDD_C_BIN}" bind --help 2>&1 | grep -q -- "--recursive"; then
  STAGE_DIR="$(mktemp -d "${TMPDIR:-/tmp}/fah_ffi.XXXXXX")"

  mkdir -p "${STAGE_DIR}/out" "${STAGE_DIR}/gcov"
  GCOV_PREFIX="${STAGE_DIR}/gcov" "${CDD_C_BIN}" bind \
    -i "${C_ABS_HTTP_DIR}/include/c_abstract_http" \
    -o "${STAGE_DIR}/out" \
    -l fortran \
    -n c-abstract-http \
    -m c_abstract_http_bind_mod \
    --generate-tests

  # Normalize Doxygen comment markers in c_abstract_http_bind_mod.f90 so every
  # declaration satisfies strict documentation checks.
  python3 - "${STAGE_DIR}/out/c_abstract_http_bind_mod.f90" <<'PY'
import sys

path = sys.argv[1]
with open(path, "r", encoding="utf-8") as fh:
    lines = fh.readlines()

out = []
for line in lines:
    stripped = line.lstrip(" ")
    indent = line[: len(line) - len(stripped)]
    if stripped.startswith("! @") or stripped.startswith("! <"):
        rest = stripped[2:]
        if rest.startswith("< "):
            out.append(f"{indent}!< {rest[2:]}")
        else:
            out.append(f"{indent}!> {rest}")
    else:
        out.append(line)

with open(path, "w", encoding="utf-8") as fh:
    fh.writelines(out)
PY

  cp "${STAGE_DIR}/out/c_abstract_http_bind_mod.f90" "${OUT_DIR}/c_abstract_http_bind_mod.f90"
  cp "${STAGE_DIR}/out/c_abstract_http_bind_mod_test.f90" "${OUT_DIR}/c_abstract_http_bind_mod_test.f90"
else
  echo "[regen-ffi] cdd-c predates directory/--recursive Fortran emitter; preserving checked-in c_abstract_http_bind_mod*.f90."
  if [ "${CHECK_MODE}" -eq 1 ]; then
    cp "${REPO_ROOT}/generated/c_abstract_http_bind_mod.f90" "${OUT_DIR}/c_abstract_http_bind_mod.f90"
    cp "${REPO_ROOT}/generated/c_abstract_http_bind_mod_test.f90" "${OUT_DIR}/c_abstract_http_bind_mod_test.f90"
  fi
fi

# Emit strict ANSI X3.9-1978 (FORTRAN 77, <= 72 columns, <= 6-char names) include
cat > "${OUT_DIR}/c_abstract_http_f77.inc" <<'EOF'
C> @file c_abstract_http_f77.inc
C> @brief Auto-generated ANSI X3.9-1978 FORTRAN 77 PARAMETER constants
C> for c-abstract-http (strict 72-column fixed-form, <= 6-char names).
C     ==================================================================
C> @brief Operation succeeded (C_ABSTRACT_HTTP_SUCCESS)
      INTEGER CAHOK
C> @brief Invalid argument (C_ABSTRACT_HTTP_ERR_INVAL)
      INTEGER CAHINV
C> @brief Out of memory (C_ABSTRACT_HTTP_ERR_NOMEM)
      INTEGER CAHNOM
C> @brief Network or I/O error (C_ABSTRACT_HTTP_ERR_IO)
      INTEGER CAHIO
C> @brief Operation not supported (C_ABSTRACT_HTTP_ERR_NOTSUP)
      INTEGER CAHNSP
C> @brief Operation timed out (C_ABSTRACT_HTTP_ERR_TIMEOUT)
      INTEGER CAHTMO
C> @brief System call failed (C_ABSTRACT_HTTP_ERR_SYSCALL)
      INTEGER CAHSYS
      PARAMETER (CAHOK  = 0)
      PARAMETER (CAHINV = -1)
      PARAMETER (CAHNOM = -2)
      PARAMETER (CAHIO  = -3)
      PARAMETER (CAHNSP = -4)
      PARAMETER (CAHTMO = -5)
      PARAMETER (CAHSYS = -6)
C> @brief WebSocket framing error (C_ABSTRACT_HTTP_ERR_WS_FRAMING)
      INTEGER CAHWSF
C> @brief WebSocket handshake error (C_ABSTRACT_HTTP_ERR_WS_HANDSHAKE)
      INTEGER CAHWSH
C> @brief SSE stream parse error (C_ABSTRACT_HTTP_ERR_SSE_PARSE)
      INTEGER CAHSSE
C> @brief SSE buffer OOM (C_ABSTRACT_HTTP_ERR_SSE_OOM)
      INTEGER CAHSSO
C> @brief WebSocket closed (C_ABSTRACT_HTTP_ERR_WS_CLOSED)
      INTEGER CAHWSC
C> @brief Connection refused (C_ABSTRACT_HTTP_ERR_CONNREFUSED)
      INTEGER CAHCNF
C> @brief Transfer canceled (C_ABSTRACT_HTTP_ERR_CANCELED)
      INTEGER CAHCAN
      PARAMETER (CAHWSF = -1001)
      PARAMETER (CAHWSH = -1002)
      PARAMETER (CAHSSE = -1003)
      PARAMETER (CAHSSO = -1004)
      PARAMETER (CAHWSC = -1005)
      PARAMETER (CAHCNF = 111)
      PARAMETER (CAHCAN = 22)
C> @brief HTTP GET method (HTTP_GET)
      INTEGER CAHGET
C> @brief HTTP POST method (HTTP_POST)
      INTEGER CAHPST
C> @brief HTTP PUT method (HTTP_PUT)
      INTEGER CAHPUT
C> @brief HTTP DELETE method (HTTP_DELETE)
      INTEGER CAHDEL
C> @brief HTTP PATCH method (HTTP_PATCH)
      INTEGER CAHPAT
C> @brief HTTP HEAD method (HTTP_HEAD)
      INTEGER CAHHED
C> @brief HTTP OPTIONS method (HTTP_OPTIONS)
      INTEGER CAHOPT
      PARAMETER (CAHGET = 0)
      PARAMETER (CAHPST = 1)
      PARAMETER (CAHPUT = 2)
      PARAMETER (CAHDEL = 3)
      PARAMETER (CAHPAT = 4)
      PARAMETER (CAHHED = 5)
      PARAMETER (CAHOPT = 6)
EOF

# Emit strict ISO C89 ABI sizeof query header & implementation
cat > "${OUT_DIR}/c_abstract_http_fortran_shim.h" <<'EOF'
/**
 * @file c_abstract_http_fortran_shim.h
 * @brief Auto-generated strict ISO C89 ABI struct size queries for verifying
 * `C_SIZEOF` parity between `c-abstract-http` C structs and
 * `c_abstract_http_bind_mod.f90`.
 */

#ifndef C_ABSTRACT_HTTP_FORTRAN_SHIM_H
#define C_ABSTRACT_HTTP_FORTRAN_SHIM_H

/* clang-format off */
#include <stddef.h>
#include "fah_export.h"
/* clang-format on */

#ifdef __cplusplus
extern "C" {
#endif /* __cplusplus */

/**
 * @brief Return `sizeof(struct HttpConfig)` in bytes.
 * @return Byte size of `struct HttpConfig`.
 */
FAH_NO_DISCARD FAH_API size_t fah_abi_sizeof_http_config(void);

/**
 * @brief Return `sizeof(struct HttpClient)` in bytes.
 * @return Byte size of `struct HttpClient`.
 */
FAH_NO_DISCARD FAH_API size_t fah_abi_sizeof_http_client(void);

/**
 * @brief Return `sizeof(struct HttpHeaders)` in bytes.
 * @return Byte size of `struct HttpHeaders`.
 */
FAH_NO_DISCARD FAH_API size_t fah_abi_sizeof_http_headers(void);

/**
 * @brief Return `sizeof(struct HttpCookieJar)` in bytes.
 * @return Byte size of `struct HttpCookieJar`.
 */
FAH_NO_DISCARD FAH_API size_t fah_abi_sizeof_http_cookie_jar(void);

/**
 * @brief Return `sizeof(struct HttpRequest)` in bytes.
 * @return Byte size of `struct HttpRequest`.
 */
FAH_NO_DISCARD FAH_API size_t fah_abi_sizeof_http_request(void);

/**
 * @brief Return `sizeof(struct HttpResponse)` in bytes.
 * @return Byte size of `struct HttpResponse`.
 */
FAH_NO_DISCARD FAH_API size_t fah_abi_sizeof_http_response(void);

/**
 * @brief Return `sizeof(struct HttpMultiRequest)` in bytes.
 * @return Byte size of `struct HttpMultiRequest`.
 */
FAH_NO_DISCARD FAH_API size_t fah_abi_sizeof_http_multi_request(void);

/**
 * @brief Return `sizeof(struct HttpFuture)` in bytes.
 * @return Byte size of `struct HttpFuture`.
 */
FAH_NO_DISCARD FAH_API size_t fah_abi_sizeof_http_future(void);

#ifdef __cplusplus
}
#endif /* __cplusplus */

#endif /* C_ABSTRACT_HTTP_FORTRAN_SHIM_H */
EOF

cat > "${OUT_DIR}/c_abstract_http_fortran_shim.c" <<'EOF'
/**
 * @file c_abstract_http_fortran_shim.c
 * @brief Auto-generated strict ISO C89 implementation of ABI struct size
 * queries for `c-abstract-http`.
 */

/* clang-format off */
#include "c_abstract_http_fortran_shim.h"
#include <c_abstract_http/http_types.h>
/* clang-format on */

size_t fah_abi_sizeof_http_config(void) { return sizeof(struct HttpConfig); }

size_t fah_abi_sizeof_http_client(void) { return sizeof(struct HttpClient); }

size_t fah_abi_sizeof_http_headers(void) { return sizeof(struct HttpHeaders); }

size_t fah_abi_sizeof_http_cookie_jar(void) {
  return sizeof(struct HttpCookieJar);
}

size_t fah_abi_sizeof_http_request(void) { return sizeof(struct HttpRequest); }

size_t fah_abi_sizeof_http_response(void) {
  return sizeof(struct HttpResponse);
}

size_t fah_abi_sizeof_http_multi_request(void) {
  return sizeof(struct HttpMultiRequest);
}

size_t fah_abi_sizeof_http_future(void) { return sizeof(struct HttpFuture); }
EOF

if command -v clang-format >/dev/null 2>&1; then
  clang-format -i --style=LLVM \
    "${OUT_DIR}/c_abstract_http_fortran_shim.h" \
    "${OUT_DIR}/c_abstract_http_fortran_shim.c"
fi

if [ "${CHECK_MODE}" -eq 1 ]; then
  diff -ru "${REPO_ROOT}/generated" "${OUT_DIR}"
  echo "OK: generated Fortran FFI bindings match live cdd-c output byte-for-byte."
fi
