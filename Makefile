# Lab: the whole system on two throwaway Multipass VMs. See "How to test" in README.md.
#
#   make lab-up        create both VMs and prepare their disks and test data
#   make lab-run       deploy family-cloud.yml
#   make lab-test      deploy again (must change nothing), then run the scenarios
#   make lab-verify    run only the scenarios (lab/verify.yml) and the restore drill
#   make lab-destroy   delete both VMs and everything the lab saved locally
#
# Windows (WSL): make lab-up MULTIPASS=multipass.exe
# Other VMs: export LAB_IP and LAB_BACKUP_IP, then make lab-prepare lab-run lab-test

SHELL := /bin/bash

MULTIPASS ?= multipass
SSH_PUBKEY ?= $(HOME)/.ssh/id_ed25519.pub
PLAYBOOK := ansible-playbook -i lab/inventory.yml

vm_ip = $(shell $(MULTIPASS) info $(1) 2>/dev/null | awk '/IPv4/ {print $$2; exit}' | tr -d '\r')
# The Multipass VM wins over an old LAB_IP left in the shell; LAB_IP and
# LAB_BACKUP_IP from the environment are used only when there is no such VM.
LAB_IP := $(or $(call vm_ip,family-cloud),$(LAB_IP))
LAB_BACKUP_IP := $(or $(call vm_ip,backup),$(LAB_BACKUP_IP))
export LAB_IP LAB_BACKUP_IP

.PHONY: lab-up lab-prepare lab-run lab-test lab-verify lab-destroy

# Polls 'cloud-init status' instead of 'cloud-init status --wait': a long
# 'multipass exec' can hang on the host after the command in the VM has ended.
lab-up:
	@test -f "$(SSH_PUBKEY)" || { echo "ERROR: $(SSH_PUBKEY) not found. Run: ssh-keygen -t ed25519"; exit 1; }
	@$(MULTIPASS) info family-cloud >/dev/null 2>&1 || $(MULTIPASS) launch 24.04 --name family-cloud --cpus 2 --memory 4G --disk 25G
	@$(MULTIPASS) info backup >/dev/null 2>&1 || $(MULTIPASS) launch 24.04 --name backup --cpus 1 --memory 1G --disk 10G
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

# --flush-cache: new VMs reuse the old host names, so cached facts (addresses,
# Python path) from an earlier lab must not apply to them.
lab-prepare:
	@mkdir -p lab/.state
	$(PLAYBOOK) lab/prepare.yml --flush-cache

lab-run:
	$(PLAYBOOK) family-cloud.yml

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

lab-destroy:
	-@for ip in $(LAB_IP) $(LAB_BACKUP_IP); do ssh-keygen -R "$$ip" >/dev/null 2>&1; done
	-$(MULTIPASS) delete --purge family-cloud backup
	rm -rf lab/.state
