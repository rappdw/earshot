# earshot gates. `make check` is what the /step build loop and its verifier
# run in the sandbox. CI runs the same scripts (apps/ci/ci.yml).
.PHONY: check check-cli check-core check-apple apple-project lint

SH_FILES := $(wildcard bin/earshot install.sh tests/*.sh apps/ci/*.sh)

check: lint check-cli check-core

# The command-line tool's suites, until it is retired.
check-cli:
	@if [ -f tests/run.sh ]; then bash tests/run.sh; else echo "check-cli: no CLI tests"; fi

# The shared Swift package.
check-core:
	@bash apps/ci/check-core.sh

# Both Xcode apps. Needs a Mac with Xcode: CI's macOS runner or your own.
check-apple:
	@bash apps/ci/check-apple.sh

# Install a pinned XcodeGen if needed and generate apps/Earshot.xcodeproj.
apple-project:
	@bash apps/ci/check-apple.sh --generate-only

lint:
	@for f in $(SH_FILES); do bash -n "$$f" || exit 1; done; echo "bash syntax OK"
	@if command -v shellcheck >/dev/null 2>&1; then \
	   shellcheck -S warning $(SH_FILES) && echo "shellcheck OK"; \
	 else echo "shellcheck not installed, skipped (CI runs it)"; fi
	@if ls python/*.py >/dev/null 2>&1; then python3 -m py_compile python/*.py tests/*.py && echo "python compiles"; fi
	@python3 -I apps/ci/trim_prompt_cases.py --check && echo "trim_prompt table matches python/earmark.py"
	@python3 -I apps/ci/summary_reference.py --check && echo "summary reference matches python/summarize.py"
	@python3 -I apps/ci/request_key_cases.py --check && echo "request keys match python/transcribe.py and python/summarize.py"
	@python3 -I apps/ci/call_labels.py --check && echo "call label fixture matches apps/ci/call_labels.py"
	@python3 -I -m unittest discover -s apps/ci -p 'test_*.py'
	@bash apps/ci/parse_swift.sh
	@python3 -I apps/ci/apple_config.py --check && echo "apple config OK (sandbox, entitlement allowlist, no iCloud keys, privacy manifests)"
	@python3 -I apps/ci/app_icon.py --check && echo "app icons match apps/art/SoundMargin.png"
	@python3 -I apps/ci/app_name.py --check && echo "app name: no visible earshot, SoundMargin written once"
	@python3 -c 'import json; [json.load(open(f)) for f in (".claude-plugin/plugin.json", ".claude-plugin/marketplace.json")]; print("manifests OK")'
