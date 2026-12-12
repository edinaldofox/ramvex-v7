FROM ubuntu:24.04 AS dev

RUN apt-get update \
    && apt-get install -y --no-install-recommends binutils make nasm \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /workspace

FROM dev AS vulkan

RUN apt-get update \
    && apt-get install -y --no-install-recommends libvulkan1 mesa-vulkan-drivers vulkan-validationlayers \
    && rm -rf /var/lib/apt/lists/*
