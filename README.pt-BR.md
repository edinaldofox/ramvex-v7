<p align="center"><img src="assets/logo.png" alt="RAMVEX" width="280"></p>
<h1 align="center">RAMVEX — RAM Vector Execution</h1>
<p align="center"><a href="README.md">English</a> | Português (Brasil)</p>

## Sobre o projeto

Motor experimental de inferência de IA com runtime próprio integralmente em Assembly, RAM como armazenamento central dos pesos, GPUs heterogêneas e processamento especulativo. A hipótese é maximizar tokens úteis por byte lido e minimizar comunicação PCIe.

**Estado** · A arquitetura V7 tem arena de memória, cache KV e bloco Transformer escalar validados em testes. A CLI prevê o próximo ID de token com um modelo GGUF sintético.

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
