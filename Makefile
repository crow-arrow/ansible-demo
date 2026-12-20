SHELL := /bin/bash

MULTIPASS ?= multipass
SSH_PUBKEY ?= $(HOME)/.ssh/id_ed25519.pub
PLAYBOOK := ansible-playbook -i lab/inventory.yml
DEPLOY := ansible-playbook --ask-vault-pass

vm_ip = $(shell $(MULTIPASS) info $(1) 2>/dev/null | awk '/IPv4/ {print $$2; exit}' | tr -d '\r')
LAB_IP := $(or $(call vm_ip,family-cloud),$(LAB_IP))
LAB_BACKUP_IP := $(or $(call vm_ip,backup),$(LAB_BACKUP_IP))
export LAB_IP LAB_BACKUP_IP

.PHONY: deploy deploy-new-data-disk new-data-disk lab-up lab-prepare lab-run lab-new-data-disk lab-test lab-verify lab-destroy

deploy:
	$(DEPLOY) family-cloud.yml --flush-cache

deploy-new-data-disk:
	$(DEPLOY) family-cloud.yml --flush-cache -e data_disk_format=true

new-data-disk:
	$(DEPLOY) family-cloud.yml --tags data_disk -e data_disk_format=true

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

lab-prepare:
	@mkdir -p lab/.state
	$(PLAYBOOK) lab/prepare.yml --flush-cache

lab-run:
	$(PLAYBOOK) family-cloud.yml

lab-new-data-disk:
	$(PLAYBOOK) family-cloud.yml --tags data_disk -e data_disk_format=true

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
