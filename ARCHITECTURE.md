# Architecture of `fortran-abstract-http`

## System Overview

`fortran-abstract-http` bridges [`c-abstract-http`](https://github.com/SamuelMarks/c-abstract-http) (strict C89 portable HTTP/1.1–3, OAuth2, WebSockets, SSE, and concurrency runtime) to **all 12 historical and modern specifications of FORTRAN / Fortran (1957–2023)** using [`cdd-c`](https://github.com/SamuelMarks/cdd-c) and a layered zero-panic ISO C89 FFI runtime.

```mermaid
flowchart TB
    subgraph L3["Layer 3: 12 Idiomatic Fortran Standard Layers (src/)"]
        TA["Tier A (1957-1962): fah_f57..fah_f62\nIH1* (A1), FH2* (/FAH2CM/), FH3* (A4 + FahPollQueue),\nFH4* (BLOCK DATA FAH4BD + EXTERNAL callbacks)"]
        TB["Tier B (1966-1978): fah_f66 & fah_f77\nFH6* (ANSI 66 Hollerith), FH7*/FHS* + fah77.inc\n(CHARACTER*(*), Multipart, OAuth2, Multi, Modalities)"]
        TC["Tier C (1991-1997): fah_f90_mod & fah_f95_mod\nPrivate Handle TYPEs, OPTIONAL, OPERATOR(==),\nPURE Observers & ELEMENTAL Status Predicates"]
        TD["Tier D (2004-2023): fah_f2003..fah_f2023 + fortran_abstract_http\nOOP CLASS + FINAL RAII, F2008 SUBMODULE + CONTIGUOUS INT8(:),\nF2018 TYPE(*) DIMENSION(..), F2023 F_C_STRING & LEN=: Pointer Views"]
    end

    subgraph L2["Layer 2: Strict ISO C89 FFI Runtime (src/ffi/, 9 TUs + ABI Shim)"]
        REG["fah_handle_registry.c\nThread-Safe 4096-Slot Registry\n(21 Tags, 9-Bit Gen, Positive 31-Bit IDs)"]
        STR["fah_hollerith.c & fah_f77_strings.c\nA1/A4 Endian-Neutral Codecs &\nConfigurable fah_charlen_t (size_t / int)"]
        CFI["fah_cfi_c89.c\nPure ISO C89 CFI_cdesc_t Shim\n(Verified vs ISO_Fortran_binding.h)"]
        CB["fah_callbacks.c\nFahPollQueue (FORTRAN I-III FIFO) &\nRe-Entrant EXTERNAL / BIND(C) Trampolines"]
        BRG["fah_c_bridge.c & fah_fortran_entries.c\nHTTP, OAuth2, WS, SSE, Multi & Modalities\n+ fah_alloc.c (FAH_TEST_OOM) & fah_error.c"]
    end

    subgraph L1["Layer 1: Deterministic cdd-c Raw Bindings (generated/)"]
        RAW["c_abstract_http_bind_mod.f90 (ISO_C_BINDING)\nc_abstract_http_f77.inc (F77 PARAMETERs)\nc_abstract_http_fortran_shim.{h,c} (sizeof Parity)"]
    end

    subgraph UP["Upstream c-abstract-http ISO C89 Engine"]
        CAH["Pluggable Transports & TLS\nNSURLSession | libcurl | WinHTTP | Raw Sockets\nlibuv | libevent | libsoup3 | QUIC/HTTP3\nOpenSSL | mbedTLS | CommonCrypto | Schannel"]
    end

    TA & TB & TC --> BRG
    TD --> RAW
    TD --> BRG
    BRG --> REG & STR & CFI & CB
    RAW --> CAH
    BRG --> CAH
    CB --> CAH
```

---

## Core Design Pillars

### 1. Positive 31-Bit Tagged Generation-Counted Handle Registry (`fah_handle_registry.c`)
Pre-2003 FORTRAN (FORTRAN I through Fortran 95) has no `TYPE(C_PTR)` pointer interoperability. Instead of truncating 64-bit C pointers into 32-bit `INTEGER` variables (which corrupts memory on 64-bit platforms), every C object is registered in a static 4096-slot table returning a **positive 31-bit signed integer** (`fah_handle_t > 0`):
- **Bit 31 (`0`)**: Guarantees `handle > 0` so 1957 FORTRAN (I) 3-way arithmetic `IF (IHNDL) neg, zero, pos` always takes the positive branch on valid handles.
- **Bits 26–30 (5 bits)**: `fah_handle_tag_t` (`1..21`), catching cross-type handle misuse (`FAH_ERR_BAD_HANDLE_TAG`).
- **Bits 17–25 (9 bits)**: Non-zero generation counter (`1..511`), catching use-after-free and double-free deterministically (`FAH_ERR_STALE_HANDLE`).
- **Bits 0–16 (17 bits)**: 1-based slot index (`1..4096`) for $O(1)$ lookup without heap allocation.

### 2. Multi-Era String & Payload Codecs (`fah_hollerith.c`, `fah_f77_strings.c`)
- **FORTRAN I & II (1957–1958)**: Unpacked `INTEGER` ASCII character-code arrays (`1` character per `INTEGER` element) validated against `0..255` (`FAH_ERR_HOLLERITH_DECODE`).
- **FORTRAN III, IV & 66 (1958–1966)**: Packed 4-character-per-32-bit-`INTEGER` Hollerith words (`4HGET `) reading raw storage-unit byte order identically on little-endian and big-endian architectures.
- **FORTRAN 77, Fortran 90 & Fortran 95**: Compiler-independent `CHARACTER*(*)` hidden trailing length (`fah_charlen_t`: `size_t` on modern `gfortran >= 8` / `flang`, or `int` via `-DFAH_LEGACY_INT_CHARLEN=ON` for `f2c` / legacy ABIs).
- **Fortran 2003–2023**: Zero-copy `C_F_POINTER` (`CONTIGUOUS` `INT8(:)` in F2008), TS 29113 `CFI_cdesc_t` descriptors (F2018), and native `F_C_STRING` + deferred-length scalar `CHARACTER(LEN=:), POINTER` views (F2023).

### 3. Strict ISO C89 `CFI_cdesc_t` Descriptor Shim (`fah_cfi_c89.c`)
Fortran 2018 TS 29113 `<ISO_Fortran_binding.h>` uses C99 `<stdint.h>` and flexible array members. To keep 100% of library `.c` files strict ISO C89 (`-std=c89 -pedantic`), `include/fah_cfi_c89.h` defines a layout-identical C89 descriptor (`fah_cfi_cdesc_t`) supporting both zero-copy contiguous arrays and arbitrary-rank strided slices (`mat(1:2, 1:4:2)`), verified at test time by `tests/c/test_abi_layout.c` against the compiler's `<ISO_Fortran_binding.h>`.

### 4. Callback Trampolines, 4-Byte Short-Slice Padding & `FahPollQueue` (`fah_callbacks.c`)
- **FORTRAN I–III**: Procedure arguments (`EXTERNAL`) did not exist until 1962 FORTRAN IV. `FahPollQueue` (`FAH_TAG_POLL_QUEUE = 21`) queues HTTP body chunks, WebSocket frames, and SSE events in C FIFO nodes so FORTRAN I–III loops pull events via `IHPQPP` / `FH3POL` using arithmetic `IF`.
- **FORTRAN IV–2023**: Re-entrant C trampolines invoke Fortran `EXTERNAL` / `BIND(C)` callbacks with integer context IDs (`IUID`), translating non-zero return codes into cooperative `FAH_ERR_CANCELED` termination without unwinding across FFI frames. Short (`< 4`-byte) or `NULL` slices are exposed through a 4-byte blank-padded stack view (`fah_pad4_view`) so classical FORTRAN IV/66 `INTEGER BUF(1)` callbacks never read past short heap buffers while `>= 4`-byte payloads remain zero-copy.

### 5. Single Unified Error Enum (`fah_error.h`)
All 19 `c_abstract_http_error_t` codes and 9 FFI-specific failure codes map 1-to-1 into `fah_error_code_t`, accompanied by `fah_error_category_of`, `fah_error_is_retryable`, and `fah_error_format` (`[SYMBOL] op: message`).
