# Inferência escalar a partir de GGUF

Na raiz do projeto, a demonstração compila o runtime, monta um GGUF sintético e prevê o próximo ID para o prefixo `1 3 0`.

~~~bash
docker compose exec -T dev make -s demo
~~~

O comando imprime `2`. No host, `make -s demo` gera o arquivo em `build/dense_demo.gguf`. Com esse arquivo ou outro do [perfil GGUF `ramvex`](../models/dense/README.md#perfil-gguf-ramvex), execute a CLI diretamente.

~~~bash
./build/ramvex next-token build/dense_demo.gguf 1 3 0
~~~

A entrada é uma sequência de IDs decimais e a saída é um ID numérico. Os IDs começam em zero e o tamanho do prefixo deve caber na tabela de posições. O runtime soma os embeddings de token e de posição absoluta para cada entrada, executa o bloco Transformer em ordem e projeta a ativação final em um logit por ID. O maior logit determina a escolha greedy. Em caso de empate, vence o menor ID.

A CLI retorna `0` no sucesso, `2` para uso incorreto ou IDs com sintaxe inválida e `1` para falha ao abrir ou executar o modelo. Erros de entrada e cálculo são enviados à saída de erro.

## ABI

`dense_model_next_token` recebe um `DenseModelF32` mapeado em `rdi`, um vetor de IDs `uint64_t` em `rsi`, o número de IDs em `rdx` e o endereço gravável do próximo ID em `rcx`. Descritor, IDs e saída exigem alinhamento de oito bytes. O chamador mantém o descritor e os pesos estáveis, fornece a saída separada e aguarda todas as chamadas antes de fechar o mapa.

Cada chamada cria um cache KV e duas arenas de trabalho. Chamadas concorrentes podem compartilhar o mapa de pesos com saídas próprias. A função retorna `0` ou `-errno`, restaura o `MXCSR` e preserva o ID de saída em caso de falha. `-EINVAL` indica argumento ou ID inválido, `-ENOSPC` indica prefixo acima da capacidade e `-EOVERFLOW` indica overflow em tamanho ou endereço. Erros de alocação e cálculo também são propagados. [Testes e limites da Sprint 9](../../docs/SPRINTS.md#sprint-9--primeiro-token-a-partir-de-gguf)
