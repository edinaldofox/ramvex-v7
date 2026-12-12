# Motor especulativo
Começar com greedy linear e modelos com tokenização compatível. Depois sampling exato: candidato x~q, aceitar com min(1,p(x)/q(x)); rejeição amostra distribuição normalizada max(0,p-q). Se todos aceitos, amostrar token adicional de p. Tratar EOS, limites, q=0, precisão e filtros de sampling coerentes. KV do draft e target devem refletir prefixo confirmado; token extra/correção pode exigir processamento posterior.
Árvores inspiradas em SpecExec: orçamento de nós, poda, posições e máscara de atenção ancestral; validar algoritmo de amostragem próprio antes de afirmar equivalência. Não aplicar fórmula linear indiscriminadamente a árvores.
Scheduler ajusta janela pelo ganho observado, latência e taxa de aceitação. Comparar GPU dedicada, compartilhada e CPU. Sobreposição só para tarefas independentes; draft depende do prefixo confirmado. Fallback sem especulação quando pior.

## Cache KV transacional

Abra `kv_cache_checkpoint` antes de produzir candidatos. `kv_cache_get_draft` expõe o prefixo confirmado e provisório para verificação. Feche as vistas provisórias e use `kv_cache_commit` com a quantidade inicial aceita ou `kv_cache_rollback` para descarte total. Depois do fechamento, o chamador pode anexar o par K/V da correção ou do token extra em uma chamada convencional. [Contrato do cache KV](../src/memory/core/README.md#cache-kv-de-cpu)
