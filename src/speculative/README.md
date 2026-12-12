# Especulação

O [cache KV transacional](../memory/core/README.md#cache-kv-de-cpu) permite abrir um checkpoint, anexar pares provisórios, confirmar um prefixo aceito ou descartar todo o rascunho. O verificador fornece a quantidade aceita ao cache.

O teste `kv_speculation_test` usa uma projeção escalar FP32 e argmax em um vocabulário sintético. Ele compara a aceitação parcial seguida de correção com a geração convencional e confere todos os pares K/V e o próximo token. A verificação de um Transformer denso e o sampling exato seguem no [roadmap](../../docs/ROADMAP.md).
