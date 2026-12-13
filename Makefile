.PHONY: check
check:
	@for f in install.sh .local/bin/* .config/hypr/scripts/*.sh; do \
		[ -f "$$f" ] || continue; \
		if head -n 1 "$$f" | grep -q 'bash'; then bash -n "$$f" || exit 1; else sh -n "$$f" || exit 1; fi; \
	done; echo "syntax OK"
	@if command -v niri >/dev/null 2>&1; then niri validate -c .config/niri/config.kdl && echo "niri validate OK"; else echo "niri not found, skipping validate"; fi
	@if command -v shellcheck >/dev/null 2>&1; then shellcheck -S warning install.sh .local/bin/* || exit 1; else echo "shellcheck not found, skipping"; fi
