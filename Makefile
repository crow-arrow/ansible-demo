SHELL := /bin/bash

MULTIPASS ?= multipass
SSH_PUBKEY ?= $(HOME)/.ssh/id_ed25519.pub
LAYOUT ?= full
LAB_INVENTORY := $(if $(filter cold_only,$(LAYOUT)),lab/inventory-cold-only.yml,lab/inventory.yml)
LAB_LAYOUT_VARS := $(if $(filter full,$(LAYOUT)),,-e @lab/layouts/$(LAYOUT).yml)
PLAYBOOK := ansible-playbook -i $(LAB_INVENTORY) $(LAB_LAYOUT_VARS)
DEPLOY := ansible-playbook --ask-vault-pass
VENV := .venv
TOOLS := $(VENV)/bin

vm_ip = $(shell $(MULTIPASS) info $(1) 2>/dev/null | awk '/IPv4/ {print $$2; exit}' | tr -d '\r')
LAB_IP := $(or $(call vm_ip,family-cloud),$(LAB_IP))
LAB_BACKUP_IP := $(or $(call vm_ip,backup),$(LAB_BACKUP_IP))
export LAB_IP LAB_BACKUP_IP

.PHONY: tools check check-quick lint molecule hooks deploy deploy-new-disk new-disk require-disk lab-up lab-prepare lab-run lab-new-disk lab-test lab-verify lab-scenario-1 lab-scenario-2 lab-scenario-3 lab-scenario-4 lab-scenario-5 lab-scenario-6 lab-boot-without-data-disk lab-layout require-layout lab-rebuild lab-destroy

tools: $(VENV)/.installed

$(VENV)/.installed: requirements-dev.txt
	python3 -m venv $(VENV)
	$(TOOLS)/pip install -q -r requirements-dev.txt
	@touch $@

check: check-quick lint
	@echo "OK: all checks passed"

lint: $(VENV)/.installed
	@echo "--- ansible-lint"
	@ANSIBLE_HOME="$$PWD/.ansible" $(TOOLS)/ansible-lint

molecule: $(VENV)/.installed
	@PATH="$$PWD/$(TOOLS):$$PATH" ANSIBLE_HOME="$$PWD/.ansible" \
	  $(TOOLS)/molecule test $(if $(ROLE),-s $(ROLE),--all)

check-quick: $(VENV)/.installed
	@set -eu; work=$$(mktemp -d "$${TMPDIR:-/tmp}/ansible-demo-check.XXXXXX"); \
	trap 'rm -rf -- "$$work"' EXIT; \
	export ANSIBLE_INVENTORY=inventories/example/hosts.yml ANSIBLE_CACHE_PLUGIN=memory \
	  ANSIBLE_HOME="$$work/home" ANSIBLE_LOCAL_TEMP="$$work/tmp" \
	  LAB_IP=192.0.2.10 LAB_BACKUP_IP=192.0.2.20; \
	echo "--- syntax check"; \
	ansible-playbook family-cloud.yml --syntax-check >/dev/null; \
	ansible-playbook -i lab/inventory.yml lab/prepare.yml --syntax-check >/dev/null; \
	ansible-playbook -i lab/inventory.yml lab/verify.yml --syntax-check >/dev/null; \
	ansible-playbook restore-drill.yml --syntax-check >/dev/null; \
	echo "--- handler names"; \
	"$$(head -1 "$$(command -v ansible-playbook)" | sed 's/^#!//')" tests/check_handler_names.py; \
	echo "--- disk layout pre-flight"; \
	tests/check-disk-layout.sh; \
	echo "--- render the shell scripts"; \
	ansible-playbook tests/render-scripts.yml -e render_dir="$$work/scripts/example" >/dev/null; \
	ansible-playbook -i lab/inventory.yml tests/render-scripts.yml -e render_dir="$$work/scripts/lab" >/dev/null; \
	echo "--- shellcheck"; \
	find "$$work/scripts" -name '*.sh' -print0 | xargs -0 $(TOOLS)/shellcheck; \
	$(TOOLS)/shellcheck -x lab/scenarios/*.sh lab/scenarios/remote/*.sh scripts/*.sh tests/check-disk-layout.sh .githooks/pre-commit; \
	echo "--- ruff"; \
	$(TOOLS)/ruff check --no-cache .

hooks:
	git config core.hooksPath .githooks
	@echo "OK: git runs .githooks/pre-commit before each commit"

deploy:
	$(DEPLOY) family-cloud.yml --flush-cache

require-disk:
	@case "$(DISK)" in /dev/disk/by-id/*) ;; *) echo "ERROR: give the new disk as the inventory names it: DISK=/dev/disk/by-id/<disk-id>"; exit 1 ;; esac

deploy-new-disk: require-disk
	$(DEPLOY) family-cloud.yml --flush-cache -e disk_preparation_format=$(DISK)

new-disk: require-disk
	$(DEPLOY) family-cloud.yml --tags disk_preparation -e disk_preparation_format=$(DISK)

require-layout:
	@case "$(LAYOUT)" in full|remote_only|cold_only) ;; *) echo "ERROR: LAYOUT is '$(LAYOUT)'. Use full, remote_only or cold_only"; exit 1 ;; esac

lab-up: require-layout
	@test -f "$(SSH_PUBKEY)" || { echo "ERROR: $(SSH_PUBKEY) not found. Run: ssh-keygen -t ed25519"; exit 1; }
	@$(MULTIPASS) info family-cloud >/dev/null 2>&1 || $(MULTIPASS) launch 26.04 --name family-cloud --cpus 2 --memory 4G --disk 25G
	@$(MULTIPASS) info backup >/dev/null 2>&1 || $(MULTIPASS) launch 26.04 --name backup --cpus 1 --memory 1G --disk 10G
	@key="$$(cat "$(SSH_PUBKEY)")"; \
	for vm in family-cloud backup; do \
	  echo "--- $$vm: wait for the first-boot setup, add the SSH key"; \
	  status=""; \
	  for i in $$(seq 1 60); do \
	    status=$$($(MULTIPASS) exec $$vm -- cloud-init status </dev/null 2>/dev/null | awk '/^status:/ {print $$2}'); \
	    case "$$status" in done|degraded*|error) break ;; esac; \
	    sleep 5; \
	  done; \
	  case "$$status" in done|degraded*) ;; *) echo "ERROR: cloud-init on $$vm: $${status:-no answer}"; exit 1 ;; esac; \
	  $(MULTIPASS) exec $$vm -- bash -c "grep -qxF '$$key' ~/.ssh/authorized_keys || echo '$$key' >> ~/.ssh/authorized_keys" </dev/null; \
	  ip=$$($(MULTIPASS) info $$vm | awk '/IPv4/ {print $$2; exit}' | tr -d '\r'); \
	  ssh -o StrictHostKeyChecking=accept-new -o BatchMode=yes ubuntu@"$$ip" true; \
	done
	@$(MAKE) --no-print-directory lab-prepare

lab-prepare:
	@mkdir -p lab/.state
	$(PLAYBOOK) lab/prepare.yml --flush-cache

lab-run:
	$(PLAYBOOK) family-cloud.yml

lab-new-disk: require-disk
	$(PLAYBOOK) family-cloud.yml --tags disk_preparation -e disk_preparation_format=$(DISK)

lab-test:
	@mkdir -p lab/.state
	@set -o pipefail; $(PLAYBOOK) family-cloud.yml | tee lab/.state/second-run.log
	@if grep -E 'changed=[1-9]' lab/.state/second-run.log; then \
	  echo "ERROR: the second deploy changed something, see lab/.state/second-run.log"; exit 1; \
	fi
	@echo "OK: the second deploy changed nothing"
	@$(MAKE) --no-print-directory lab-verify

lab-verify:
	$(PLAYBOOK) lab/verify.yml
	$(PLAYBOOK) restore-drill.yml

lab-scenario-1 lab-scenario-2 lab-scenario-3 lab-scenario-4 lab-scenario-5 lab-scenario-6:
	lab/scenarios/scenario-$(@:lab-scenario-%=%).sh

lab-boot-without-data-disk:
	lab/scenarios/boot-without-data-disk.sh

lab-layout: require-layout
	@test "$(LAYOUT)" != full || { echo "ERROR: give the smaller disk layout to test: LAYOUT=remote_only or LAYOUT=cold_only"; exit 1; }
	@$(MAKE) --no-print-directory lab-rebuild LAYOUT=$(LAYOUT)
	@$(MAKE) --no-print-directory lab-run lab-test LAYOUT=$(LAYOUT)
	@echo "OK: disk layout $(LAYOUT) passed, back to the full disk layout"
	@$(MAKE) --no-print-directory lab-rebuild LAYOUT=full
	@$(MAKE) --no-print-directory lab-run lab-test LAYOUT=full

lab-rebuild:
	-@for ip in $(LAB_IP) $(LAB_BACKUP_IP); do ssh-keygen -R "$$ip" >/dev/null 2>&1; done
	-$(MULTIPASS) delete --purge family-cloud backup
	@$(MAKE) --no-print-directory lab-up

lab-destroy:
	-@for ip in $(LAB_IP) $(LAB_BACKUP_IP); do ssh-keygen -R "$$ip" >/dev/null 2>&1; done
	-$(MULTIPASS) delete --purge family-cloud backup
	rm -rf lab/.state
