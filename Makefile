IMAGE ?= claude-code
TAG ?= local
IMAGE_REF := $(IMAGE):$(TAG)
DOCKERFILE ?= Dockerfile
CONTEXT ?= .
CLAUDE_VERSION ?= $(shell npm view @anthropic-ai/claude-code version)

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
	@- docker run \
		--rm \
		-ti \
		-e HOST_UID=$(shell id -u) \
		-e HOST_GID=$(shell id -g) \
		-v ${PWD}:/work \
		-w /work \
		--env-file .env \
		-v ${PWD}/.claude-container:/home/hostuser/.claude \
		-v ${PWD}/.claude-container/.claude.json:/home/hostuser/.claude.json \
		$(IMAGE_REF)

clean:
	@echo "Removing image $(IMAGE_REF)..."
	- docker image inspect $(IMAGE_REF) >/dev/null 2>&1 && docker rmi $(IMAGE_REF) || true
