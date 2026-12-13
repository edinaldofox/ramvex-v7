NASM ?= nasm
PYTHON3 ?= python3
LD ?= ld
BUILD_DIR ?= build
VULKAN_LOADER ?= -l:libvulkan.so.1
ELF_INTERPRETER ?= /lib64/ld-linux-x86-64.so.2
SPIRV_AS ?= spirv-as
SPIRV_VAL ?= spirv-val
VULKAN_MATVEC_SPV ?= $(BUILD_DIR)/matvec_f32.spv
VULKAN_Q8_SPV ?= $(BUILD_DIR)/matvec_q8_0.spv
VULKAN_K_SPV ?= $(BUILD_DIR)/matvec_k.spv
QWEN3_FULL_SPV ?= $(BUILD_DIR)/qwen3_full.spv
MATVEC_OBJECTS = $(addprefix $(BUILD_DIR)/,matvec_f32.o matvec_f32_avx2.o cpu_features.o)
DENSE_OBJECTS = $(addprefix $(BUILD_DIR)/,arena.o gguf_mapping.o gguf_parser.o \
                kv_cache.o attention_f32.o transformer_block.o model_mapping.o next_token.o) $(MATVEC_OBJECTS)
STORIES_OBJECTS = $(addprefix $(BUILD_DIR)/,stories_mapping.o stories_decode.o stories_greedy.o stories_lookup.o sampling.o stories_sampling.o)
QWEN3_OBJECTS = $(addprefix $(BUILD_DIR)/,qwen3_mapping.o qwen3_decode.o gguf_weights.o matvec_k_avx2.o row_pool.o)
QWEN3_VULKAN_OBJECTS = $(addprefix $(BUILD_DIR)/,qwen3_vulkan_projection.o qwen3_vulkan_full.o qwen3_vulkan_weights.o qwen3_vulkan_cache.o)
RAMVEX_COMMON_OBJECTS = $(BUILD_DIR)/cpu_info.o $(BUILD_DIR)/model_info.o \
                        $(DENSE_OBJECTS) $(STORIES_OBJECTS) $(QWEN3_OBJECTS) $(BUILD_DIR)/inference_cli.o \
                        $(BUILD_DIR)/stories_verify_cli.o $(BUILD_DIR)/sentencepiece.o $(BUILD_DIR)/bpe.o $(BUILD_DIR)/tokenizer_cli.o
VULKAN_OBJECTS = $(addprefix $(BUILD_DIR)/,vulkan_device.o vulkan_transfer.o vulkan_matvec.o)
.PHONY: all vulkan test demo test-qwen3 test-vulkan-qwen3 test-vulkan test-vulkan-compute test-vulkan-stories benchmark-memory clean
.DELETE_ON_ERROR:

all: $(BUILD_DIR)/ramvex

vulkan: $(BUILD_DIR)/ramvex-vulkan

$(BUILD_DIR):
	mkdir -p "$@"

$(BUILD_DIR)/main.o: src/main.asm | $(BUILD_DIR)
	$(NASM) -f elf64 -o "$@" "$<"

$(BUILD_DIR)/main_vulkan.o: src/main.asm | $(BUILD_DIR)
	$(NASM) -f elf64 -DRAMVEX_WITH_VULKAN=1 -o "$@" "$<"

$(BUILD_DIR)/cpu_features.o: src/core/cpu_features.asm include/cpu_features.inc | $(BUILD_DIR)
	$(NASM) -f elf64 -I include/ -o "$@" "$<"

$(BUILD_DIR)/cpu_info.o: src/core/cpu_info.asm include/cpu_features.inc include/linux.inc | $(BUILD_DIR)
	$(NASM) -f elf64 -I include/ -o "$@" "$<"

$(BUILD_DIR)/cpu_features_mock.o: src/core/cpu_features.asm include/cpu_features.inc tests/fixtures/cpu_probes.inc | $(BUILD_DIR)
	$(NASM) -f elf64 -I include/ -p tests/fixtures/cpu_probes.inc -Dcpu_detect_features=cpu_detect_features_mock -o "$@" "$<"

$(BUILD_DIR)/cpu_features_test.o: tests/cpu_features_test.asm include/cpu_features.inc include/linux.inc | $(BUILD_DIR)
	$(NASM) -f elf64 -I include/ -o "$@" "$<"

$(BUILD_DIR)/arena.o: src/memory/core/arena.asm include/structures.inc include/linux.inc | $(BUILD_DIR)
	$(NASM) -f elf64 -I include/ -o "$@" "$<"

$(BUILD_DIR)/kv_cache.o: src/memory/core/kv_cache.asm include/structures.inc include/linux.inc | $(BUILD_DIR)
	$(NASM) -f elf64 -I include/ -o "$@" "$<"

$(BUILD_DIR)/matvec_f32.o: src/compute/cpu/scalar/matvec_f32.asm include/linux.inc include/cpu_features.inc include/gguf.inc | $(BUILD_DIR)
	$(NASM) -f elf64 -I include/ -o "$@" "$<"

$(BUILD_DIR)/matvec_f32_avx2.o: src/compute/cpu/avx2/matvec_f32.asm include/gguf.inc include/linux.inc | $(BUILD_DIR)
	$(NASM) -f elf64 -I include/ -o "$@" "$<"

$(BUILD_DIR)/attention_f32.o: src/compute/cpu/scalar/attention_f32.asm include/structures.inc include/linux.inc | $(BUILD_DIR)
	$(NASM) -f elf64 -I include/ -o "$@" "$<"

$(BUILD_DIR)/transformer_block.o: src/models/dense/transformer_block.asm include/transformer.inc include/structures.inc include/linux.inc | $(BUILD_DIR)
	$(NASM) -f elf64 -I include/ -o "$@" "$<"

$(BUILD_DIR)/model_mapping.o: src/models/dense/model_mapping.asm include/dense_model.inc include/gguf.inc include/transformer.inc include/linux.inc | $(BUILD_DIR)
	$(NASM) -f elf64 -I include/ -o "$@" "$<"

$(BUILD_DIR)/next_token.o: src/inference/next_token.asm include/dense_decode.inc include/dense_model.inc include/gguf.inc include/transformer.inc include/structures.inc include/linux.inc | $(BUILD_DIR)
	$(NASM) -f elf64 -I include/ -o "$@" "$<"

$(BUILD_DIR)/inference_cli.o: src/inference/cli.asm include/dense_decode.inc include/dense_model.inc include/stories260k.inc include/gguf.inc include/transformer.inc include/structures.inc include/linux.inc | $(BUILD_DIR)
	$(NASM) -f elf64 -I include/ -o "$@" "$<"

$(BUILD_DIR)/model_info.o: src/inference/model_info.asm include/gguf.inc include/linux.inc | $(BUILD_DIR)
	$(NASM) -f elf64 -I include/ -o "$@" "$<"

$(BUILD_DIR)/stories_text_cli.o: src/inference/stories_text_cli.asm include/stories260k.inc include/spm_vocab.inc include/gguf.inc include/structures.inc include/linux.inc | $(BUILD_DIR)
	$(NASM) -f elf64 -I include/ -o "$@" "$<"

$(BUILD_DIR)/stories_text_vulkan_cli.o: src/inference/stories_text_cli.asm include/stories260k.inc include/spm_vocab.inc include/gguf.inc include/structures.inc include/linux.inc include/stories_vulkan.inc include/vulkan_matvec.inc include/vulkan_transfer.inc include/vulkan_abi.inc | $(BUILD_DIR)
	$(NASM) -f elf64 -I include/ -DRAMVEX_WITH_VULKAN -o "$@" "$<"

$(BUILD_DIR)/stories_vulkan_projection.o: src/models/stories260k/vulkan_projection.asm include/stories260k.inc include/gguf.inc include/structures.inc include/linux.inc include/stories_vulkan.inc include/vulkan_matvec.inc include/vulkan_transfer.inc include/vulkan_abi.inc | $(BUILD_DIR)
	$(NASM) -f elf64 -I include/ -o "$@" "$<"

$(BUILD_DIR)/stories_verify_cli.o: src/inference/stories_verify_cli.asm include/stories260k.inc include/spm_vocab.inc include/gguf.inc include/structures.inc include/linux.inc | $(BUILD_DIR)
	$(NASM) -f elf64 -I include/ -o "$@" "$<"

$(BUILD_DIR)/stories_greedy.o: src/speculative/stories_greedy.asm include/stories260k.inc include/structures.inc include/gguf.inc include/linux.inc | $(BUILD_DIR)
	$(NASM) -f elf64 -I include/ -o "$@" "$<"

$(BUILD_DIR)/stories_lookup.o: src/speculative/stories_lookup.asm include/stories260k.inc include/structures.inc include/gguf.inc include/linux.inc | $(BUILD_DIR)
	$(NASM) -f elf64 -I include/ -o "$@" "$<"

$(BUILD_DIR)/sampling.o: src/speculative/sampling.asm include/stories260k.inc include/structures.inc include/gguf.inc include/linux.inc | $(BUILD_DIR)
	$(NASM) -f elf64 -I include/ -o "$@" "$<"

$(BUILD_DIR)/stories_sampling.o: src/speculative/stories_sampling.asm include/stories260k.inc include/structures.inc include/gguf.inc include/linux.inc | $(BUILD_DIR)
	$(NASM) -f elf64 -I include/ -o "$@" "$<"

$(BUILD_DIR)/stories_mapping.o: src/models/stories260k/mapping.asm include/stories260k.inc include/structures.inc include/gguf.inc include/linux.inc | $(BUILD_DIR)
	$(NASM) -f elf64 -I include/ -o "$@" "$<"

$(BUILD_DIR)/stories_decode.o: src/models/stories260k/decode.asm include/stories260k.inc include/structures.inc include/gguf.inc include/linux.inc | $(BUILD_DIR)
	$(NASM) -f elf64 -I include/ -o "$@" "$<"

QWEN3_HEADERS = $(addprefix include/,qwen3.inc cpu_row_pool.inc structures.inc gguf.inc linux.inc)

$(BUILD_DIR)/qwen3_cli.o: src/inference/qwen3_cli.asm $(QWEN3_HEADERS) | $(BUILD_DIR)
	$(NASM) -f elf64 -I include/ -o "$@" "$<"

QWEN3_VULKAN_HEADERS = $(QWEN3_HEADERS) $(addprefix include/,qwen3_vulkan.inc qwen3_gpu.inc vulkan_matvec.inc vulkan_transfer.inc vulkan_abi.inc)

$(BUILD_DIR)/qwen3_vulkan_cli.o: src/inference/qwen3_cli.asm $(QWEN3_VULKAN_HEADERS) | $(BUILD_DIR)
	$(NASM) -f elf64 -I include/ -DRAMVEX_WITH_VULKAN -o "$@" "$<"

$(BUILD_DIR)/qwen3_vulkan_projection.o: src/models/qwen3/vulkan_projection.asm $(QWEN3_VULKAN_HEADERS) | $(BUILD_DIR)
	$(NASM) -f elf64 -I include/ -o "$@" "$<"

$(BUILD_DIR)/qwen3_mapping.o: src/models/qwen3/mapping.asm $(QWEN3_HEADERS) | $(BUILD_DIR)
	$(NASM) -f elf64 -I include/ -o "$@" "$<"

$(BUILD_DIR)/qwen3_decode.o: src/models/qwen3/decode.asm $(QWEN3_HEADERS) include/cpu_features.inc | $(BUILD_DIR)
	$(NASM) -f elf64 -I include/ -o "$@" "$<"

$(BUILD_DIR)/gguf_weights.o: src/compute/cpu/scalar/gguf_weights.asm include/gguf.inc include/linux.inc | $(BUILD_DIR)
	$(NASM) -f elf64 -I include/ -o "$@" "$<"

$(BUILD_DIR)/matvec_k_avx2.o: src/compute/cpu/avx2/matvec_k.asm include/gguf.inc include/linux.inc | $(BUILD_DIR)
	$(NASM) -f elf64 -I include/ -o "$@" "$<"

$(BUILD_DIR)/row_pool.o: src/compute/cpu/row_pool.asm include/cpu_row_pool.inc include/structures.inc include/gguf.inc include/linux.inc | $(BUILD_DIR)
	$(NASM) -f elf64 -I include/ -o "$@" "$<"

$(BUILD_DIR)/sentencepiece.o: src/tokenizer/sentencepiece.asm include/spm_vocab.inc include/structures.inc include/gguf.inc include/linux.inc | $(BUILD_DIR)
	$(NASM) -f elf64 -I include/ -o "$@" "$<"

$(BUILD_DIR)/bpe.o: src/tokenizer/bpe.asm include/spm_vocab.inc include/structures.inc include/gguf.inc include/linux.inc | $(BUILD_DIR)
	$(NASM) -f elf64 -I include/ -o "$@" "$<"

$(BUILD_DIR)/tokenizer_cli.o: src/tokenizer/cli.asm include/spm_vocab.inc include/structures.inc include/gguf.inc include/linux.inc | $(BUILD_DIR)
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

$(BUILD_DIR)/matvec_bench.o: benchmarks/matvec/batch.asm | $(BUILD_DIR)
	$(NASM) -f elf64 -o "$@" "$<"

$(BUILD_DIR)/matvec_test.o: tests/matvec_test.asm include/structures.inc include/linux.inc | $(BUILD_DIR)
	$(NASM) -f elf64 -I include/ -o "$@" "$<"

$(BUILD_DIR)/matvec_avx2_test.o: tests/matvec_avx2_test.asm include/structures.inc include/linux.inc include/gguf.inc | $(BUILD_DIR)
	$(NASM) -f elf64 -I include/ -o "$@" "$<"

$(BUILD_DIR)/attention_test.o: tests/attention_test.asm include/structures.inc include/linux.inc | $(BUILD_DIR)
	$(NASM) -f elf64 -I include/ -o "$@" "$<"

$(BUILD_DIR)/transformer_block_test.o: tests/transformer_block_test.asm include/transformer.inc include/structures.inc include/linux.inc | $(BUILD_DIR)
	$(NASM) -f elf64 -I include/ -o "$@" "$<"

$(BUILD_DIR)/decode_session_test.o: tests/decode_session_test.asm include/dense_decode.inc include/dense_model.inc include/gguf.inc include/transformer.inc include/structures.inc include/linux.inc | $(BUILD_DIR)
	$(NASM) -f elf64 -I include/ -o "$@" "$<"

$(BUILD_DIR)/gguf_test.o: tests/gguf_test.asm include/gguf.inc include/linux.inc | $(BUILD_DIR)
	$(NASM) -f elf64 -I include/ -o "$@" "$<"

$(BUILD_DIR)/kv_cache_test.o: tests/kv_cache_test.asm include/structures.inc include/linux.inc | $(BUILD_DIR)
	$(NASM) -f elf64 -I include/ -o "$@" "$<"

$(BUILD_DIR)/kv_speculation_test.o: tests/kv_speculation_test.asm include/structures.inc include/linux.inc | $(BUILD_DIR)
	$(NASM) -f elf64 -I include/ -o "$@" "$<"

$(BUILD_DIR)/vulkan_device.o: src/compute/gpu/vulkan/device.asm include/vulkan_transfer.inc include/vulkan_abi.inc include/linux.inc | $(BUILD_DIR)
	$(NASM) -f elf64 -I include/ -o "$@" "$<"

$(BUILD_DIR)/gpu_info.o: src/compute/gpu/vulkan/gpu_info.asm include/vulkan_transfer.inc include/vulkan_abi.inc include/linux.inc | $(BUILD_DIR)
	$(NASM) -f elf64 -I include/ -o "$@" "$<"

$(BUILD_DIR)/vulkan_transfer.o: src/compute/gpu/vulkan/transfer.asm include/vulkan_transfer.inc include/vulkan_abi.inc include/linux.inc | $(BUILD_DIR)
	$(NASM) -f elf64 -I include/ -o "$@" "$<"

$(BUILD_DIR)/vulkan_transfer_test.o: tests/vulkan_transfer_test.asm include/vulkan_transfer.inc include/vulkan_abi.inc include/linux.inc | $(BUILD_DIR)
	$(NASM) -f elf64 -I include/ -o "$@" "$<"

$(BUILD_DIR)/vulkan_memory_type_test.o: tests/vulkan_memory_type_test.asm include/vulkan_abi.inc include/linux.inc | $(BUILD_DIR)
	$(NASM) -f elf64 -I include/ -o "$@" "$<"

$(BUILD_DIR)/vulkan_copy_bench.o: benchmarks/transfer/copy.asm include/vulkan_transfer.inc include/vulkan_abi.inc include/linux.inc | $(BUILD_DIR)
	$(NASM) -f elf64 -I include/ -o "$@" "$<"

$(BUILD_DIR)/matvec_f32.spv: src/compute/gpu/kernels/matvec_f32.spvasm | $(BUILD_DIR)
	$(SPIRV_AS) --target-env vulkan1.0 "$<" -o "$@"
	$(SPIRV_VAL) --target-env vulkan1.0 "$@"

$(BUILD_DIR)/matvec_q8_0.spv: src/compute/gpu/kernels/matvec_q8_0.spvasm | $(BUILD_DIR)
	$(SPIRV_AS) --target-env vulkan1.0 "$<" -o "$@"
	$(SPIRV_VAL) --target-env vulkan1.0 "$@"

$(BUILD_DIR)/matvec_k.spv: src/compute/gpu/kernels/matvec_k.spvasm | $(BUILD_DIR)
	$(SPIRV_AS) --target-env vulkan1.0 "$<" -o "$@"
	$(SPIRV_VAL) --target-env vulkan1.0 "$@"

$(BUILD_DIR)/qwen3_full.spv: src/compute/gpu/kernels/qwen3_full.spvasm | $(BUILD_DIR)
	$(SPIRV_AS) --target-env vulkan1.0 "$<" -o "$@"
	$(SPIRV_VAL) --target-env vulkan1.0 "$@"

$(BUILD_DIR)/qwen3_vulkan_full.o: src/models/qwen3/vulkan_full.asm $(QWEN3_FULL_SPV) $(QWEN3_VULKAN_HEADERS) | $(BUILD_DIR)
	$(NASM) -f elf64 -I include/ -DQWEN3_FULL_SPV='"$(QWEN3_FULL_SPV)"' -o "$@" "$<"

$(BUILD_DIR)/qwen3_vulkan_weights.o: src/models/qwen3/vulkan_weights.asm $(QWEN3_VULKAN_HEADERS) | $(BUILD_DIR)
	$(NASM) -f elf64 -I include/ -o "$@" "$<"

$(BUILD_DIR)/qwen3_vulkan_cache.o: src/models/qwen3/vulkan_cache.asm $(QWEN3_VULKAN_HEADERS) | $(BUILD_DIR)
	$(NASM) -f elf64 -I include/ -o "$@" "$<"

$(BUILD_DIR)/vulkan_matvec.o: src/compute/gpu/vulkan/matvec.asm $(VULKAN_MATVEC_SPV) $(VULKAN_Q8_SPV) $(VULKAN_K_SPV) include/gguf.inc include/vulkan_matvec.inc include/vulkan_transfer.inc include/vulkan_abi.inc include/linux.inc | $(BUILD_DIR)
	$(NASM) -f elf64 -I include/ -DVULKAN_MATVEC_SPV='"$(VULKAN_MATVEC_SPV)"' \
	    -DVULKAN_Q8_SPV='"$(VULKAN_Q8_SPV)"' -DVULKAN_K_SPV='"$(VULKAN_K_SPV)"' -o "$@" "$<"

$(BUILD_DIR)/vulkan_matvec_test.o: tests/vulkan_matvec_test.asm include/gguf.inc include/vulkan_matvec.inc include/vulkan_transfer.inc include/vulkan_abi.inc include/structures.inc include/linux.inc | $(BUILD_DIR)
	$(NASM) -f elf64 -I include/ -o "$@" "$<"

$(BUILD_DIR)/ramvex: $(BUILD_DIR)/main.o $(RAMVEX_COMMON_OBJECTS) $(BUILD_DIR)/stories_text_cli.o $(BUILD_DIR)/qwen3_cli.o
	$(LD) -z noexecstack -o "$@" $^

$(BUILD_DIR)/ramvex-vulkan: $(BUILD_DIR)/main_vulkan.o $(RAMVEX_COMMON_OBJECTS) $(BUILD_DIR)/stories_text_vulkan_cli.o $(BUILD_DIR)/gpu_info.o \
                           $(BUILD_DIR)/stories_vulkan_projection.o $(BUILD_DIR)/qwen3_vulkan_cli.o \
                           $(QWEN3_VULKAN_OBJECTS) $(VULKAN_OBJECTS)
	$(LD) -z noexecstack -dynamic-linker "$(ELF_INTERPRETER)" -o "$@" $^ $(VULKAN_LOADER)

$(BUILD_DIR)/arena_test: $(BUILD_DIR)/arena_test.o $(BUILD_DIR)/arena.o
	$(LD) -z noexecstack -o "$@" $^

$(BUILD_DIR)/arena_bench: $(BUILD_DIR)/arena_bench.o $(BUILD_DIR)/arena.o
	$(LD) -z noexecstack -o "$@" $^

$(BUILD_DIR)/matvec_test: $(BUILD_DIR)/matvec_test.o $(MATVEC_OBJECTS) $(BUILD_DIR)/arena.o
	$(LD) -z noexecstack -o "$@" $^

$(BUILD_DIR)/matvec_avx2_test: $(BUILD_DIR)/matvec_avx2_test.o $(MATVEC_OBJECTS) $(BUILD_DIR)/arena.o
	$(LD) -z noexecstack -o "$@" $^

$(BUILD_DIR)/attention_test: $(BUILD_DIR)/attention_test.o $(BUILD_DIR)/attention_f32.o \
                             $(BUILD_DIR)/kv_cache.o $(BUILD_DIR)/arena.o
	$(LD) -z noexecstack -o "$@" $^

$(BUILD_DIR)/transformer_block_test: $(BUILD_DIR)/transformer_block_test.o $(BUILD_DIR)/transformer_block.o \
                                     $(BUILD_DIR)/attention_f32.o $(MATVEC_OBJECTS) \
                                     $(BUILD_DIR)/kv_cache.o $(BUILD_DIR)/arena.o
	$(LD) -z noexecstack -o "$@" $^

$(BUILD_DIR)/decode_session_test: $(BUILD_DIR)/decode_session_test.o $(DENSE_OBJECTS)
	$(LD) -z noexecstack -o "$@" $^

$(BUILD_DIR)/gguf_test: $(BUILD_DIR)/gguf_test.o $(BUILD_DIR)/gguf_mapping.o $(BUILD_DIR)/gguf_parser.o
	$(LD) -z noexecstack -o "$@" $^

$(BUILD_DIR)/kv_cache_test: $(BUILD_DIR)/kv_cache_test.o $(BUILD_DIR)/kv_cache.o $(BUILD_DIR)/arena.o
	$(LD) -z noexecstack -o "$@" $^

$(BUILD_DIR)/kv_speculation_test: $(BUILD_DIR)/kv_speculation_test.o $(BUILD_DIR)/kv_cache.o \
                                 $(BUILD_DIR)/arena.o $(MATVEC_OBJECTS)
	$(LD) -z noexecstack -o "$@" $^

$(BUILD_DIR)/vulkan_transfer_test: $(BUILD_DIR)/vulkan_transfer_test.o $(BUILD_DIR)/vulkan_device.o $(BUILD_DIR)/vulkan_transfer.o
	$(LD) -z noexecstack -dynamic-linker "$(ELF_INTERPRETER)" -o "$@" $^ $(VULKAN_LOADER)

$(BUILD_DIR)/vulkan_memory_type_test: $(BUILD_DIR)/vulkan_memory_type_test.o $(BUILD_DIR)/vulkan_device.o
	$(LD) -z noexecstack -dynamic-linker "$(ELF_INTERPRETER)" -o "$@" $^ $(VULKAN_LOADER)

$(BUILD_DIR)/vulkan_copy_bench: $(BUILD_DIR)/vulkan_copy_bench.o $(BUILD_DIR)/vulkan_device.o $(BUILD_DIR)/vulkan_transfer.o
	$(LD) -z noexecstack -dynamic-linker "$(ELF_INTERPRETER)" --wrap=vkWaitForFences -o "$@" $^ $(VULKAN_LOADER)

$(BUILD_DIR)/vulkan_matvec_test: $(BUILD_DIR)/vulkan_matvec_test.o $(BUILD_DIR)/vulkan_matvec.o \
                                $(BUILD_DIR)/vulkan_transfer.o $(BUILD_DIR)/vulkan_device.o \
                                $(MATVEC_OBJECTS) $(BUILD_DIR)/arena.o
	$(LD) -z noexecstack -dynamic-linker "$(ELF_INTERPRETER)" -o "$@" $^ $(VULKAN_LOADER)

$(BUILD_DIR)/cpu_features_test: $(BUILD_DIR)/cpu_features_test.o $(BUILD_DIR)/cpu_features.o $(BUILD_DIR)/cpu_features_mock.o
	$(LD) -z noexecstack -o "$@" $^

test: $(BUILD_DIR)/ramvex $(BUILD_DIR)/cpu_features_test $(BUILD_DIR)/arena_test $(BUILD_DIR)/matvec_test $(BUILD_DIR)/gguf_test \
      $(BUILD_DIR)/kv_cache_test $(BUILD_DIR)/kv_speculation_test $(BUILD_DIR)/attention_test \
      $(BUILD_DIR)/transformer_block_test $(BUILD_DIR)/decode_session_test $(BUILD_DIR)/matvec_avx2_test
	"$(BUILD_DIR)/ramvex"
	"$(BUILD_DIR)/cpu_features_test"
	bash tests/run_cpu_info.sh "$(BUILD_DIR)/ramvex"
	"$(BUILD_DIR)/arena_test"
	"$(BUILD_DIR)/matvec_test"
	"$(BUILD_DIR)/matvec_avx2_test"
	bash tests/run_gguf.sh "$(BUILD_DIR)/gguf_test" $(NASM)
	bash tests/run_gguf_info.sh "$(BUILD_DIR)/ramvex" $(NASM)
	"$(BUILD_DIR)/kv_cache_test"
	"$(BUILD_DIR)/kv_speculation_test"
	"$(BUILD_DIR)/attention_test"
	"$(BUILD_DIR)/transformer_block_test"
	bash tests/run_dense_model.sh "$(BUILD_DIR)/ramvex" "$(BUILD_DIR)/decode_session_test" $(NASM)
	bash tests/run_spm_vocab.sh "$(BUILD_DIR)/ramvex" $(NASM)
	bash tests/run_stories_gguf.sh "$(BUILD_DIR)/ramvex" $(NASM)

demo: $(BUILD_DIR)/ramvex $(BUILD_DIR)/dense_demo.gguf
	"$(BUILD_DIR)/ramvex" next-token "$(BUILD_DIR)/dense_demo.gguf" 1 3 0

$(BUILD_DIR)/qwen3_session_test.o: tests/qwen3_session_test.asm $(QWEN3_HEADERS) | $(BUILD_DIR)
	$(NASM) -f elf64 -I include/ -o "$@" "$<"

$(BUILD_DIR)/qwen3_session_test: $(BUILD_DIR)/qwen3_session_test.o $(QWEN3_OBJECTS) $(DENSE_OBJECTS)
	$(LD) -z noexecstack -o "$@" $^

$(BUILD_DIR)/cpu_row_pool_test.o: tests/cpu_row_pool_test.asm include/cpu_row_pool.inc include/structures.inc include/gguf.inc include/linux.inc | $(BUILD_DIR)
	$(NASM) -f elf64 -I include/ -o "$@" "$<"

$(BUILD_DIR)/cpu_row_pool_test: $(BUILD_DIR)/cpu_row_pool_test.o $(BUILD_DIR)/row_pool.o $(BUILD_DIR)/gguf_weights.o $(BUILD_DIR)/arena.o $(MATVEC_OBJECTS)
	$(LD) -z noexecstack -o "$@" $^

test-qwen3: $(BUILD_DIR)/ramvex $(BUILD_DIR)/qwen3_session_test $(BUILD_DIR)/cpu_row_pool_test
	"$(BUILD_DIR)/cpu_row_pool_test"
	$(PYTHON3) tests/check_qwen3.py "$<" "$(BUILD_DIR)/qwen3_session_test"
	LD="$(LD)" $(PYTHON3) benchmarks/matvec/run_k.py --build "$(BUILD_DIR)" --check-only

$(BUILD_DIR)/qwen3_session_vulkan_test.o: tests/qwen3_session_test.asm $(QWEN3_VULKAN_HEADERS) | $(BUILD_DIR)
	$(NASM) -f elf64 -I include/ -DRAMVEX_WITH_VULKAN -o "$@" "$<"

$(BUILD_DIR)/qwen3_session_vulkan_test: $(BUILD_DIR)/qwen3_session_vulkan_test.o $(QWEN3_OBJECTS) $(DENSE_OBJECTS) \
                                     $(QWEN3_VULKAN_OBJECTS) $(VULKAN_OBJECTS)
	$(LD) -z noexecstack -dynamic-linker "$(ELF_INTERPRETER)" -o "$@" $^ $(VULKAN_LOADER)

$(BUILD_DIR)/vulkan_wait_timeout_%.o: tests/fixtures/vulkan_wait_timeout.asm | $(BUILD_DIR)
	$(NASM) -f elf64 -DALLOW_OTHER_FENCE=1 -DTIMEOUT_CALL=$* -o "$@" "$<"

$(BUILD_DIR)/vulkan_wait_timeout_%.so: $(BUILD_DIR)/vulkan_wait_timeout_%.o
	$(LD) -shared -z noexecstack -o "$@" "$<"

QWEN3_TIMEOUT_MOCKS = $(addprefix $(BUILD_DIR)/, $(addsuffix .so, $(addprefix vulkan_wait_timeout_,5 6 7 8 9 10)))
QWEN3_UPLOAD_TIMEOUT_MOCKS = $(addprefix $(BUILD_DIR)/,vulkan_wait_timeout_1.so vulkan_wait_timeout_2.so vulkan_upload_batch_timeout.so)

$(BUILD_DIR)/vulkan_upload_batch_timeout.o: tests/fixtures/vulkan_wait_timeout.asm | $(BUILD_DIR)
	$(NASM) -f elf64 -DTIMEOUT_CALL=1 -DREQUIRE_BATCHED_COPY=1 -o "$@" "$<"

$(BUILD_DIR)/vulkan_upload_batch_timeout.so: $(BUILD_DIR)/vulkan_upload_batch_timeout.o
	$(LD) -shared -z noexecstack -o "$@" "$<"

$(BUILD_DIR)/vulkan_device_lost.o: tests/fixtures/vulkan_wait_timeout.asm | $(BUILD_DIR)
	$(NASM) -f elf64 -DTIMEOUT_CALL=4 -DWAIT_ERROR=-4 -o "$@" "$<"

$(BUILD_DIR)/vulkan_device_lost.so: $(BUILD_DIR)/vulkan_device_lost.o
	$(LD) -shared -z noexecstack -o "$@" "$<"

QWEN3_WEIGHT_MOCKS = $(addprefix $(BUILD_DIR)/vulkan_weight_,exact.so split.so packed.so workspace.so allocations.so oom.so cache.so cache_oom.so tile.so grid.so)
$(BUILD_DIR)/vulkan_weight_exact.o: QWEN3_WEIGHT_MOCK_FLAGS = -DSTORAGE_RANGE=6193
$(BUILD_DIR)/vulkan_weight_split.o: QWEN3_WEIGHT_MOCK_FLAGS = -DSTORAGE_RANGE=6191
$(BUILD_DIR)/vulkan_weight_packed.o: QWEN3_WEIGHT_MOCK_FLAGS = -DSTORAGE_RANGE=65099
$(BUILD_DIR)/vulkan_weight_workspace.o: QWEN3_WEIGHT_MOCK_FLAGS = -DSTORAGE_RANGE=1500
$(BUILD_DIR)/vulkan_weight_allocations.o: QWEN3_WEIGHT_MOCK_FLAGS = -DALLOCATION_LIMIT=2
$(BUILD_DIR)/vulkan_weight_oom.o: QWEN3_WEIGHT_MOCK_FLAGS = -DSTORAGE_RANGE=6191 -DFAIL_ALLOC=4
$(BUILD_DIR)/vulkan_weight_cache.o: QWEN3_WEIGHT_MOCK_FLAGS = -DSTORAGE_RANGE=4095
$(BUILD_DIR)/vulkan_weight_cache_oom.o: QWEN3_WEIGHT_MOCK_FLAGS = -DSTORAGE_RANGE=1048576 -DFAIL_ALLOC=3
$(BUILD_DIR)/vulkan_weight_tile.o: QWEN3_WEIGHT_MOCK_FLAGS = -DSTORAGE_RANGE=12900
$(BUILD_DIR)/vulkan_weight_grid.o: QWEN3_WEIGHT_MOCK_FLAGS = -DSTORAGE_RANGE=0xffffffff -DINDIRECT_GROUPS_X=31

$(QWEN3_WEIGHT_MOCKS:.so=.o): tests/fixtures/vulkan_weight_limits.asm include/vulkan_abi.inc Makefile | $(BUILD_DIR)
	$(NASM) -f elf64 -I include/ $(QWEN3_WEIGHT_MOCK_FLAGS) -o "$@" "$<"

$(QWEN3_WEIGHT_MOCKS): %.so: %.o
	$(LD) -shared -z noexecstack -o "$@" "$<"

test-vulkan-qwen3: $(BUILD_DIR)/ramvex $(BUILD_DIR)/qwen3_session_test $(BUILD_DIR)/ramvex-vulkan \
                  $(BUILD_DIR)/qwen3_session_vulkan_test $(QWEN3_TIMEOUT_MOCKS) $(BUILD_DIR)/vulkan_device_lost.so $(QWEN3_WEIGHT_MOCKS) $(QWEN3_UPLOAD_TIMEOUT_MOCKS)
	$(PYTHON3) tests/check_qwen3.py "$<" "$(BUILD_DIR)/qwen3_session_test" --vulkan "$(BUILD_DIR)/ramvex-vulkan" \
	    "$(BUILD_DIR)/qwen3_session_vulkan_test" $(QWEN3_TIMEOUT_MOCKS) "$(BUILD_DIR)/vulkan_device_lost.so" \
	    --weight-mocks $(QWEN3_WEIGHT_MOCKS) \
	    --upload-timeout "$(BUILD_DIR)/vulkan_wait_timeout_1.so" "$(BUILD_DIR)/vulkan_upload_batch_timeout.so"

test-vulkan: $(BUILD_DIR)/vulkan_transfer_test $(BUILD_DIR)/vulkan_memory_type_test
	"$(BUILD_DIR)/vulkan_memory_type_test"
	"$<"

test-vulkan-compute: $(BUILD_DIR)/vulkan_matvec_test
	"$<"

test-vulkan-stories: $(BUILD_DIR)/ramvex $(BUILD_DIR)/ramvex-vulkan
	bash tests/run_stories_vulkan.sh "$(BUILD_DIR)/ramvex" "$(BUILD_DIR)/ramvex-vulkan" "$(LD)" $(NASM)

benchmark-memory: $(BUILD_DIR)/arena_bench
	bash benchmarks/memory/run.sh "$<"

clean:
	rm -f "$(BUILD_DIR)/main.o" "$(BUILD_DIR)/main_vulkan.o" "$(BUILD_DIR)/cpu_features.o" "$(BUILD_DIR)/cpu_info.o" "$(BUILD_DIR)/gpu_info.o" \
	    "$(BUILD_DIR)/cpu_features_test.o" "$(BUILD_DIR)/cpu_features_mock.o" "$(BUILD_DIR)/cpu_features_test" \
	    "$(BUILD_DIR)/arena.o" "$(BUILD_DIR)/arena_test.o" \
	    "$(BUILD_DIR)/arena_bench.o" "$(BUILD_DIR)/matvec_f32.o" "$(BUILD_DIR)/matvec_f32_avx2.o" "$(BUILD_DIR)/matvec_test.o" \
	    "$(BUILD_DIR)/matvec_avx2_test.o" "$(BUILD_DIR)/matvec_avx2_test" \
	    "$(BUILD_DIR)/matvec_bench.o" \
	    "$(BUILD_DIR)/gguf_test.o" "$(BUILD_DIR)/gguf_mapping.o" "$(BUILD_DIR)/gguf_parser.o" \
	    "$(BUILD_DIR)/kv_cache.o" "$(BUILD_DIR)/kv_cache_test.o" "$(BUILD_DIR)/kv_cache_test" \
	    "$(BUILD_DIR)/kv_speculation_test.o" "$(BUILD_DIR)/kv_speculation_test" \
	    "$(BUILD_DIR)/attention_f32.o" "$(BUILD_DIR)/attention_test.o" "$(BUILD_DIR)/attention_test" \
	    "$(BUILD_DIR)/transformer_block.o" "$(BUILD_DIR)/transformer_block_test.o" "$(BUILD_DIR)/transformer_block_test" \
	    "$(BUILD_DIR)/decode_session_test.o" "$(BUILD_DIR)/decode_session_test" \
	    "$(BUILD_DIR)/model_mapping.o" "$(BUILD_DIR)/next_token.o" "$(BUILD_DIR)/inference_cli.o" "$(BUILD_DIR)/model_info.o" "$(BUILD_DIR)/dense_demo.gguf" \
	    $(STORIES_OBJECTS) $(QWEN3_OBJECTS) "$(BUILD_DIR)/stories_text_cli.o" "$(BUILD_DIR)/stories_verify_cli.o" \
	    "$(BUILD_DIR)/qwen3_session_test.o" "$(BUILD_DIR)/qwen3_session_test" \
	    "$(BUILD_DIR)/cpu_row_pool_test.o" "$(BUILD_DIR)/cpu_row_pool_test" \
	    "$(BUILD_DIR)/qwen3_session_vulkan_test.o" "$(BUILD_DIR)/qwen3_session_vulkan_test" \
	    $(QWEN3_TIMEOUT_MOCKS) $(QWEN3_TIMEOUT_MOCKS:.so=.o) \
	    $(QWEN3_UPLOAD_TIMEOUT_MOCKS) $(QWEN3_UPLOAD_TIMEOUT_MOCKS:.so=.o) \
	    $(QWEN3_WEIGHT_MOCKS) $(QWEN3_WEIGHT_MOCKS:.so=.o) \
	    "$(BUILD_DIR)/vulkan_device_lost.o" "$(BUILD_DIR)/vulkan_device_lost.so" \
	    "$(BUILD_DIR)/qwen3_cli.o" "$(BUILD_DIR)/qwen3_vulkan_cli.o" $(QWEN3_VULKAN_OBJECTS) "$(BUILD_DIR)/qwen3_full.spv" \
	    "$(BUILD_DIR)/stories_text_vulkan_cli.o" "$(BUILD_DIR)/stories_vulkan_projection.o" "$(BUILD_DIR)/ramvex-vulkan" \
	    "$(BUILD_DIR)/sentencepiece.o" "$(BUILD_DIR)/bpe.o" "$(BUILD_DIR)/tokenizer_cli.o" \
	    "$(BUILD_DIR)/vulkan_device.o" "$(BUILD_DIR)/vulkan_transfer.o" \
	    "$(BUILD_DIR)/vulkan_transfer_test.o" "$(BUILD_DIR)/vulkan_transfer_test" \
	    "$(BUILD_DIR)/vulkan_memory_type_test.o" "$(BUILD_DIR)/vulkan_memory_type_test" \
	    "$(BUILD_DIR)/vulkan_copy_bench.o" "$(BUILD_DIR)/vulkan_copy_bench" \
	    "$(BUILD_DIR)/vulkan_matvec.o" "$(BUILD_DIR)/vulkan_matvec_test.o" \
	    "$(BUILD_DIR)/vulkan_matvec_test" "$(BUILD_DIR)/matvec_f32.spv" "$(BUILD_DIR)/matvec_q8_0.spv" "$(BUILD_DIR)/matvec_k.spv" \
	    "$(BUILD_DIR)/ramvex" "$(BUILD_DIR)/arena_test" "$(BUILD_DIR)/arena_bench" \
	    "$(BUILD_DIR)/matvec_test" "$(BUILD_DIR)/gguf_test"
