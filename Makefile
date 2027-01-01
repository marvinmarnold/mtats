# SPDX-License-Identifier: MIT
# `make gate` decides whether a change may merge. The CI job, the release run, its rehearsal and the
# preflight all run it, and nothing else holds a copy of its steps.
STEPS := lines unit package smoke shell
APP := .build/mtats.app
START := $(shell date +%s)

.PHONY: gate gate-light $(STEPS)
# In the order above, also under -j: the unit step builds debug before the package is linked, and the
# package stays as the package step checked it. In a release run it is signed and shipped next.
.NOTPARALLEL:

gate: $(STEPS)
# What can depend on the version or the tag: for the second and third version of the release rehearsal.
# Of the shell tests only those that run.sh lists for that.
gate-light: export MTATS_SHELL_TESTS := versioned
gate-light: $(filter-out unit,$(STEPS))
gate gate-light:
	@echo "$@: PASS in $$(( $$(date +%s) - $(START) )) s"

lines:
	Scripts/check-lines.sh

unit:
	Scripts/check-leaks.sh swift test

package:
	Scripts/check-sdk.sh
	Scripts/package-app.sh -c release
	Scripts/check-bundle.sh $(APP) --release --signed --sparkle
	Scripts/check-package.sh $(APP)

smoke:
	Scripts/smoke-test.sh

# Builds nothing and starts no app: this alone is the gate for a change that touches only documents.
shell:
	Scripts/check-shell.sh
	Scripts/tests/run.sh
