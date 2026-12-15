.PHONY: test lint fmt fmt-check
test:
	bats tests/

lint:
	shellcheck bin/claude-remote lib/claude-remote-lib.sh lib/abtop-path/lsof install.sh

fmt:
	shfmt -w -i 2 -ci bin/ lib/ install.sh

fmt-check:
	shfmt -d -i 2 -ci bin/ lib/ install.sh
