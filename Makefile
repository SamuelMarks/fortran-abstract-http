.PHONY: all build regen-ffi ffi-check fmt fmt-check cppcheck dialect-check doc-check lint test coverage check-all clean

BUILD_DIR ?= build
COV_BUILD_DIR ?= build-coverage

all: build

build:
	@if [ ! -f $(BUILD_DIR)/CMakeCache.txt ]; then \
		cmake -S . -B $(BUILD_DIR) -DCMAKE_BUILD_TYPE=RelWithDebInfo -DBUILD_TESTING=ON -DFAH_BUILD_TESTING=ON; \
	fi
	cmake --build $(BUILD_DIR) -j

regen-ffi:
	sh scripts/regen-ffi.sh

ffi-check:
	sh scripts/regen-ffi.sh --check

fmt:
	find include src tests generated -maxdepth 3 \( -name '*.c' -o -name '*.h' \) -exec clang-format -i --style=LLVM {} +
	@if command -v ruff >/dev/null 2>&1; then \
		ruff format --no-cache --line-length 120 tools/*.py; \
	elif python3 -c "import ruff" >/dev/null 2>&1; then \
		python3 -m ruff format --no-cache --line-length 120 tools/*.py; \
	fi

fmt-check:
	find include src tests generated -maxdepth 3 \( -name '*.c' -o -name '*.h' \) -exec clang-format --dry-run --Werror --style=LLVM {} +
	@if command -v ruff >/dev/null 2>&1; then \
		ruff format --no-cache --check --line-length 120 tools/*.py; \
	elif python3 -c "import ruff" >/dev/null 2>&1; then \
		python3 -m ruff format --no-cache --check --line-length 120 tools/*.py; \
	fi

cppcheck:
	@if command -v cppcheck >/dev/null 2>&1; then \
		cppcheck --std=c89 --enable=warning,performance,portability --error-exitcode=1 \
			--inline-suppr --suppress=missingIncludeSystem --suppress=missingInclude \
			-DFAH_NO_DISCARD= -DNO_DISCARD= -DFAH_API= -DC_ABSTRACT_HTTP_API= \
			-Iinclude -Igenerated \
			include src/ffi generated/c_abstract_http_fortran_shim.c generated/c_abstract_http_fortran_shim.h; \
	fi

dialect-check:
	python3 -B tools/fah_dialect_lint.py --check-all
	python3 -B tools/fah_f3_preproc.py --check src/legacy/fah_f60.f

doc-check:
	mkdir -p docs/doxygen
	doxygen Doxyfile
	python3 -B tools/fah_doc_check.py --check-all

lint: fmt-check cppcheck dialect-check doc-check
	@if command -v ruff >/dev/null 2>&1; then \
		ruff check --no-cache --target-version py39 --select E,F,W,I,B,UP,D --ignore D203,D213 --line-length 120 tools/*.py; \
	elif python3 -c "import ruff" >/dev/null 2>&1; then \
		python3 -m ruff check --no-cache --target-version py39 --select E,F,W,I,B,UP,D --ignore D203,D213 --line-length 120 tools/*.py; \
	fi
	@if command -v mypy >/dev/null 2>&1; then \
		mypy --no-incremental --strict tools/*.py; \
	elif python3 -c "import mypy" >/dev/null 2>&1; then \
		python3 -m mypy --no-incremental --strict tools/*.py; \
	fi
	@if command -v shellcheck >/dev/null 2>&1; then \
		shellcheck --severity=warning scripts/*.sh; \
	fi
	python3 -B tools/fah_lint.py --check-all

test: build
	ctest --test-dir $(BUILD_DIR) --output-on-failure

coverage:
	sh scripts/run-coverage.sh $(COV_BUILD_DIR)

check-all: lint test coverage
	@if [ -n "$${CDD_C_BIN:-}" ] || [ -x ../cdd-c/bin/cdd-c ] || [ -x ../cdd-c/build/bin/cdd-c ] || [ -x ../cdd-c/build/cdd-c ] || command -v cdd-c >/dev/null 2>&1; then \
		sh scripts/regen-ffi.sh --check; \
	fi

clean:
	rm -rf $(BUILD_DIR) $(COV_BUILD_DIR) build-asan docs/doxygen
