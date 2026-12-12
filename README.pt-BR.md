<p align="center"><img src="assets/logo.png" alt="RAMVEX" width="280"></p>
<h1 align="center">RAMVEX — RAM Vector Execution</h1>
<p align="center"><a href="README.md">English</a> | Português (Brasil)</p>

## Sobre o projeto

Motor experimental de inferência de IA com runtime próprio integralmente em Assembly, RAM como armazenamento central dos pesos, GPUs heterogêneas e processamento especulativo. A hipótese é maximizar tokens úteis por byte lido e minimizar comunicação PCIe.

**Estado** · A CLI completa prompts de texto com os pesos treinados de Stories260K em CPU e reaproveita o cache KV entre passos. Os logits e os IDs greedy foram conferidos com uma referência escalar. [Inferência com Stories260K](src/models/stories260k/README.md)

## Pilares

- NASM x86-64 no host e SPIR-V Assembly nos kernels GPU, via Vulkan.
- Arenas sequenciais, endereçamento por offsets, pools e organização dos pesos pela ordem de execução.
- Cinco arenas: pesos, KV Cache, computação, transferência e especulação.
- Escalonamento adaptativo CPU/GPU, DMA assíncrono, prefetch e caminhos opcionais zero-copy/P2P.
- Verificação especulativa em lote, amostragem exata e rollback seguro.
- GGUF e Transformers densos como objetivos iniciais.

## Começar

```bash
sudo apt update
sudo apt install nasm binutils make
make
make test
```

O `make test` compila o executável e roda as suítes de CPU. Use `make -s demo` para prever o próximo ID de token com o modelo sintético. [Testes](tests/README.md) · [Inferência com GGUF](src/inference/README.md)

`./build/ramvex cpu-info` mostra se AVX, AVX2 e FMA estão disponíveis para o processo. [Detecção de recursos da CPU](src/core/README.md#recursos-da-cpu)

O comando `qwen3-generate` roda GGUFs de Qwen3 denso a partir de IDs de token. O carregador lê as dimensões do arquivo e aceita matrizes em oito tipos de peso. Com `--backend vulkan-only`, o binário Vulkan executa o prefill e o decode inteiros na GPU, com o cache K/V no dispositivo e sem fallback para CPU. O modo automático usa projeções Vulkan elegíveis em uma sessão híbrida. [Executar Qwen3 e conhecer a cobertura validada](src/models/qwen3/README.md)

Os comandos `tokenize` e `detokenize` convertem texto e IDs com o vocabulário SentencePiece do GGUF de Stories260K. [Demonstração](src/tokenizer/README.md)

Para a etapa GPU, instalar `libvulkan-dev`, `vulkan-tools` e `spirv-tools`. O kernel Linux e drivers externos são permitidos.

### Desenvolvimento com Docker Compose

Com Docker e o plugin Compose instalados, execute na raiz do projeto:

```bash
docker compose up -d --build
docker compose exec dev make test
docker compose exec dev bash
```

O serviço `dev` usa Ubuntu 24.04 x86-64 com NASM, Binutils e Make. A pasta do projeto fica disponível em `/workspace` para edição. Os artefatos do Make ficam em `/tmp/ramvex-build` no container e são descartados junto com ele. Essa configuração atende aos testes em CPU.

O serviço usa UID e GID `1000:1000` por padrão. Em máquinas com outros IDs, exporte `RAMVEX_UID` e `RAMVEX_GID` com os valores de `id -u` e `id -g` antes de iniciar o Compose. Use `docker compose down` para encerrar o ambiente.

Para testar as transferências Vulkan, use o serviço `vulkan`, com o nó de render da GPU. Os comandos e os ajustes de dispositivo estão no [guia do módulo Vulkan](src/compute/gpu/vulkan/README.md#executar-os-testes).

O primeiro kernel GPU executa [multiplicação matriz-vetor FP32 em SPIR-V](src/compute/gpu/kernels/README.md), com um teste que compara a saída à referência escalar.

Compile com `make vulkan` para usar `ramvex-vulkan`. Nesse binário, `stories-complete` tenta projetar os logits na GPU por padrão e recorre à CPU em caso de falha. Use `--backend cpu` para a referência escalar ou `--backend vulkan --gpu-index <índice>` para escolher uma GPU listada por `build/ramvex-vulkan gpu-info --details`. [Compilar e verificar no WSL](src/models/stories260k/README.md#verificar-no-wsl) · [Inventário Vulkan](src/compute/gpu/vulkan/README.md)

## Documentação

- [Arquitetura](docs/ARCHITECTURE.md)
- [Memória](docs/MEMORY.md)
- [Comunicação](docs/COMMUNICATION.md)
- [Especulação](docs/SPECULATION.md)
- [Modelo matemático](docs/MATHEMATICAL_MODEL.md)
- [Pesquisas](docs/RESEARCH.md)
- [Benchmarks](docs/BENCHMARKS.md)
- [Padrão Assembly](docs/ASSEMBLY_STANDARD.md)
- [Roadmap](docs/ROADMAP.md)

## Desenvolvimento com Codex

Leia [AGENTS.md](AGENTS.md), as skills em `.agents/skills/` e o [prompt inicial](PROMPT_CODEX.md). Comece pela fundação Assembly e pelas arenas de memória. Não marque tarefas concluídas sem testes nem apresente estimativas como benchmarks.

## Licença

MIT proposta, pendente de aprovação do titular. Este README não concede licença de código aberto.
