IMAGE ?= claude-code
TAG ?= local
IMAGE_REF := $(IMAGE):$(TAG)
DOCKERFILE ?= Dockerfile
CONTEXT ?= .
CLAUDE_VERSION ?= $(shell npm view @anthropic-ai/claude-code version)
SCAN_PROMPT ?= warn

-include .env

ifeq ($(CLAUDE_VERSION),)
	$(error CLAUDE_VERSION not set. Use .env: CLAUDE_VERSION=x.y.z)
endif

.PHONY: build run clean

build:
	docker build \
		--progress=plain \
		-t $(IMAGE_REF) \
		-f $(DOCKERFILE) \
		--build-arg CLAUDE_VERSION=$(CLAUDE_VERSION) \
		$(CONTEXT)

run: build
	@mkdir -p "$${XDG_CONFIG_HOME:-$$HOME/.config}/claude-box"
	@- docker run \
			--rm \
			-it \
			--cap-drop ALL \
			--security-opt no-new-privileges=true \
			-u "$$(id -u):$$(id -g)" \
			-e CLAUDE_PROFILE=box \
			-e SCAN_PROMPT=${SCAN_PROMPT} \
			-v "$${XDG_CONFIG_HOME:-$$HOME/.config}/claude-box:/home/bun/.claude" \
			-v "$${PWD}:$${PWD}" \
			-w "$${PWD}" \
			$(IMAGE_REF)

clean:
	@echo "Removing image $(IMAGE_REF)..."
	- docker image inspect $(IMAGE_REF) >/dev/null 2>&1 && docker rmi $(IMAGE_REF) || true
