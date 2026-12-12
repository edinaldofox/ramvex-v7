# Modelo matemático (hipóteses, não benchmarks)
Para modelo denso de W bytes, leitura lógica aproximada W por passo decode; cache, embeddings, MoE e KV alteram volume real. 128 GB × 100 passos = 12,8 TB lógicos. GB decimal, GiB binário.
Para k candidatos lineares e aceitação condicional constante a: E[N]=sum(a^j,j=0..k), incluindo token corretivo/extra, ignorando EOS. Para a=1, k+1. Taxas reais dependem de posição e contexto.
T_rodada = T_draft + T_verify + T_sync - T_overlap; overlap limitado por dependências e recursos. R=E[N]/T_rodada.
Limite inferior de verificação: max(bytes_RAM/B_RAM, bytes_PCIe/B_PCIe, bytes_VRAM/B_VRAM, FLOPs/P_compute), mais custos não sobrepostos; caminhos compartilhados não somam livremente. Scheduler deve modelar caminho crítico do DAG e contenção. Para operação isolada sem overlap: T=B/BW+F/P+L+Q.
Pacotes: T=V/B+ceil(V/P)*L para operações serializadas independentes; driver pode agrupar, pipeline muda resultado. 8192² FP16=128 MiB; dois vetores FP16=32 KiB; razão 4096 de tráfego para exemplo local, não speedup.
PCIe 3 x8 ~7,88 GB/s nominal por direção, x16 ~15,75; RX6600 VRAM nominal 224 GB/s. DDR4-2133 dual ~34,1 GB/s teórico. Medir valores efetivos.
Métricas: tokens/s, TTFT, TPOT p50/p95, bytes PCIe/token, bytes RAM/token, joules/token, pico RAM/VRAM, aceitação, correção. Não dividir por zero: reportar tráfego zero separadamente.
