NASM ?= nasm
LD ?= ld
BUILD_DIR ?= build
VULKAN_LOADER ?= -l:libvulkan.so.1
ELF_INTERPRETER ?= /lib64/ld-linux-x86-64.so.2
.PHONY: all test demo test-vulkan benchmark-memory clean
.DELETE_ON_ERROR:

all: $(BUILD_DIR)/ramvex

$(BUILD_DIR):
	mkdir -p "$@"

$(BUILD_DIR)/main.o: src/main.asm | $(BUILD_DIR)
	$(NASM) -f elf64 -o "$@" "$<"

$(BUILD_DIR)/arena.o: src/memory/core/arena.asm include/structures.inc include/linux.inc | $(BUILD_DIR)
	$(NASM) -f elf64 -I include/ -o "$@" "$<"

$(BUILD_DIR)/kv_cache.o: src/memory/core/kv_cache.asm include/structures.inc include/linux.inc | $(BUILD_DIR)
	$(NASM) -f elf64 -I include/ -o "$@" "$<"

$(BUILD_DIR)/matvec_f32.o: src/compute/cpu/scalar/matvec_f32.asm include/linux.inc | $(BUILD_DIR)
	$(NASM) -f elf64 -I include/ -o "$@" "$<"

$(BUILD_DIR)/attention_f32.o: src/compute/cpu/scalar/attention_f32.asm include/structures.inc include/linux.inc | $(BUILD_DIR)
	$(NASM) -f elf64 -I include/ -o "$@" "$<"

$(BUILD_DIR)/transformer_block.o: src/models/dense/transformer_block.asm include/transformer.inc include/structures.inc include/linux.inc | $(BUILD_DIR)
	$(NASM) -f elf64 -I include/ -o "$@" "$<"

$(BUILD_DIR)/model_mapping.o: src/models/dense/model_mapping.asm include/dense_model.inc include/gguf.inc include/transformer.inc include/linux.inc | $(BUILD_DIR)
	$(NASM) -f elf64 -I include/ -o "$@" "$<"

$(BUILD_DIR)/next_token.o: src/inference/next_token.asm include/dense_model.inc include/gguf.inc include/transformer.inc include/structures.inc include/linux.inc | $(BUILD_DIR)
	$(NASM) -f elf64 -I include/ -o "$@" "$<"

$(BUILD_DIR)/inference_cli.o: src/inference/cli.asm include/dense_model.inc include/gguf.inc include/transformer.inc include/linux.inc | $(BUILD_DIR)
	$(NASM) -f elf64 -I include/ -o "$@" "$<"

$(BUILD_DIR)/dense_demo.gguf: tests/fixtures/dense_demo.asm | $(BUILD_DIR)
	$(NASM) -f bin -o "$@" "$<"

$(BUILD_DIR)/gguf_mapping.o: src/models/gguf/mapping.asm include/gguf.inc include/linux.inc | $(BUILD_DIR)
	$(NASM) -f elf64 -I include/ -o "$@" "$<"

$(BUILD_DIR)/gguf_parser.o: src/models/gguf/parser.asm include/gguf.inc include/linux.inc | $(BUILD_DIR)
	$(NASM) -f elf64 -I include/ -o "$@" "$<"

$(BUILD_DIR)/arena_test.o: tests/arena_test.asm include/structures.inc include/linux.inc | $(BUILD_DIR)
	$(NASM) -f elf64 -I include/ -o "$@" "$<"

$(BUILD_DIR)/arena_bench.o: benchmarks/memory/arena_bench.asm include/structures.inc include/linux.inc | $(BUILD_DIR)
	$(NASM) -f elf64 -I include/ -o "$@" "$<"

$(BUILD_DIR)/matvec_test.o: tests/matvec_test.asm include/structures.inc include/linux.inc | $(BUILD_DIR)
	$(NASM) -f elf64 -I include/ -o "$@" "$<"

$(BUILD_DIR)/attention_test.o: tests/attention_test.asm include/structures.inc include/linux.inc | $(BUILD_DIR)
	$(NASM) -f elf64 -I include/ -o "$@" "$<"

$(BUILD_DIR)/transformer_block_test.o: tests/transformer_block_test.asm include/transformer.inc include/structures.inc include/linux.inc | $(BUILD_DIR)
	$(NASM) -f elf64 -I include/ -o "$@" "$<"

$(BUILD_DIR)/gguf_test.o: tests/gguf_test.asm include/gguf.inc include/linux.inc | $(BUILD_DIR)
	$(NASM) -f elf64 -I include/ -o "$@" "$<"

$(BUILD_DIR)/kv_cache_test.o: tests/kv_cache_test.asm include/structures.inc include/linux.inc | $(BUILD_DIR)
	$(NASM) -f elf64 -I include/ -o "$@" "$<"

$(BUILD_DIR)/kv_speculation_test.o: tests/kv_speculation_test.asm include/structures.inc include/linux.inc | $(BUILD_DIR)
	$(NASM) -f elf64 -I include/ -o "$@" "$<"

$(BUILD_DIR)/vulkan_device.o: src/compute/gpu/vulkan/device.asm include/vulkan_transfer.inc include/vulkan_abi.inc include/linux.inc | $(BUILD_DIR)
	$(NASM) -f elf64 -I include/ -o "$@" "$<"

$(BUILD_DIR)/vulkan_transfer.o: src/compute/gpu/vulkan/transfer.asm include/vulkan_transfer.inc include/vulkan_abi.inc include/linux.inc | $(BUILD_DIR)
	$(NASM) -f elf64 -I include/ -o "$@" "$<"

$(BUILD_DIR)/vulkan_transfer_test.o: tests/vulkan_transfer_test.asm include/vulkan_transfer.inc include/vulkan_abi.inc include/linux.inc | $(BUILD_DIR)
	$(NASM) -f elf64 -I include/ -o "$@" "$<"

$(BUILD_DIR)/ramvex: $(BUILD_DIR)/main.o $(BUILD_DIR)/arena.o $(BUILD_DIR)/matvec_f32.o \
                     $(BUILD_DIR)/gguf_mapping.o $(BUILD_DIR)/gguf_parser.o $(BUILD_DIR)/kv_cache.o \
                     $(BUILD_DIR)/attention_f32.o $(BUILD_DIR)/transformer_block.o \
                     $(BUILD_DIR)/model_mapping.o $(BUILD_DIR)/next_token.o $(BUILD_DIR)/inference_cli.o
	$(LD) -z noexecstack -o "$@" $^

$(BUILD_DIR)/arena_test: $(BUILD_DIR)/arena_test.o $(BUILD_DIR)/arena.o
	$(LD) -z noexecstack -o "$@" $^

$(BUILD_DIR)/arena_bench: $(BUILD_DIR)/arena_bench.o $(BUILD_DIR)/arena.o
	$(LD) -z noexecstack -o "$@" $^

$(BUILD_DIR)/matvec_test: $(BUILD_DIR)/matvec_test.o $(BUILD_DIR)/matvec_f32.o $(BUILD_DIR)/arena.o
	$(LD) -z noexecstack -o "$@" $^

$(BUILD_DIR)/attention_test: $(BUILD_DIR)/attention_test.o $(BUILD_DIR)/attention_f32.o \
                             $(BUILD_DIR)/kv_cache.o $(BUILD_DIR)/arena.o
	$(LD) -z noexecstack -o "$@" $^

$(BUILD_DIR)/transformer_block_test: $(BUILD_DIR)/transformer_block_test.o $(BUILD_DIR)/transformer_block.o \
                                     $(BUILD_DIR)/attention_f32.o $(BUILD_DIR)/matvec_f32.o \
                                     $(BUILD_DIR)/kv_cache.o $(BUILD_DIR)/arena.o
	$(LD) -z noexecstack -o "$@" $^

$(BUILD_DIR)/gguf_test: $(BUILD_DIR)/gguf_test.o $(BUILD_DIR)/gguf_mapping.o $(BUILD_DIR)/gguf_parser.o
	$(LD) -z noexecstack -o "$@" $^

$(BUILD_DIR)/kv_cache_test: $(BUILD_DIR)/kv_cache_test.o $(BUILD_DIR)/kv_cache.o $(BUILD_DIR)/arena.o
	$(LD) -z noexecstack -o "$@" $^

$(BUILD_DIR)/kv_speculation_test: $(BUILD_DIR)/kv_speculation_test.o $(BUILD_DIR)/kv_cache.o \
                                 $(BUILD_DIR)/arena.o $(BUILD_DIR)/matvec_f32.o
	$(LD) -z noexecstack -o "$@" $^

$(BUILD_DIR)/vulkan_transfer_test: $(BUILD_DIR)/vulkan_transfer_test.o $(BUILD_DIR)/vulkan_device.o $(BUILD_DIR)/vulkan_transfer.o
	$(LD) -z noexecstack -dynamic-linker "$(ELF_INTERPRETER)" -o "$@" $^ $(VULKAN_LOADER)

test: $(BUILD_DIR)/ramvex $(BUILD_DIR)/arena_test $(BUILD_DIR)/matvec_test $(BUILD_DIR)/gguf_test \
      $(BUILD_DIR)/kv_cache_test $(BUILD_DIR)/kv_speculation_test $(BUILD_DIR)/attention_test \
      $(BUILD_DIR)/transformer_block_test
	"$(BUILD_DIR)/ramvex"
	"$(BUILD_DIR)/arena_test"
	"$(BUILD_DIR)/matvec_test"
	bash tests/run_gguf.sh "$(BUILD_DIR)/gguf_test" $(NASM)
	"$(BUILD_DIR)/kv_cache_test"
	"$(BUILD_DIR)/kv_speculation_test"
	"$(BUILD_DIR)/attention_test"
	"$(BUILD_DIR)/transformer_block_test"
	bash tests/run_dense_model.sh "$(BUILD_DIR)/ramvex" $(NASM)

demo: $(BUILD_DIR)/ramvex $(BUILD_DIR)/dense_demo.gguf
	"$(BUILD_DIR)/ramvex" next-token "$(BUILD_DIR)/dense_demo.gguf" 1 3 0

test-vulkan: $(BUILD_DIR)/vulkan_transfer_test
	"$<"

benchmark-memory: $(BUILD_DIR)/arena_bench
	bash benchmarks/memory/run.sh "$<"

clean:
	rm -f "$(BUILD_DIR)/main.o" "$(BUILD_DIR)/arena.o" "$(BUILD_DIR)/arena_test.o" \
	    "$(BUILD_DIR)/arena_bench.o" "$(BUILD_DIR)/matvec_f32.o" "$(BUILD_DIR)/matvec_test.o" \
	    "$(BUILD_DIR)/gguf_test.o" "$(BUILD_DIR)/gguf_mapping.o" "$(BUILD_DIR)/gguf_parser.o" \
	    "$(BUILD_DIR)/kv_cache.o" "$(BUILD_DIR)/kv_cache_test.o" "$(BUILD_DIR)/kv_cache_test" \
	    "$(BUILD_DIR)/kv_speculation_test.o" "$(BUILD_DIR)/kv_speculation_test" \
	    "$(BUILD_DIR)/attention_f32.o" "$(BUILD_DIR)/attention_test.o" "$(BUILD_DIR)/attention_test" \
	    "$(BUILD_DIR)/transformer_block.o" "$(BUILD_DIR)/transformer_block_test.o" "$(BUILD_DIR)/transformer_block_test" \
	    "$(BUILD_DIR)/model_mapping.o" "$(BUILD_DIR)/next_token.o" "$(BUILD_DIR)/inference_cli.o" "$(BUILD_DIR)/dense_demo.gguf" \
	    "$(BUILD_DIR)/vulkan_device.o" "$(BUILD_DIR)/vulkan_transfer.o" \
	    "$(BUILD_DIR)/vulkan_transfer_test.o" "$(BUILD_DIR)/vulkan_transfer_test" \
	    "$(BUILD_DIR)/ramvex" "$(BUILD_DIR)/arena_test" "$(BUILD_DIR)/arena_bench" \
	    "$(BUILD_DIR)/matvec_test" "$(BUILD_DIR)/gguf_test"
