# Tokenizer SentencePiece em GGUF

`detokenize` lê um vocabulário de `tokenizer.ggml.model = "llama"` e converte IDs decimais em bytes. O caso de referência é o GGUF de Stories260K, com 512 tokens. O arquivo completo usado no teste tem 1.185.376 bytes. [Arquivo publicado](https://huggingface.co/ggml-org/models-moved/tree/fd8b140ebdb049a0c4f23c53c05aa986ae1c8e00/tinyllamas) · [Stories260K](https://github.com/karpathy/llama2.c/blob/master/doc/stories260K.md)

Na raiz do projeto, prepare a demonstração quando o arquivo estiver ausente.

~~~bash
make -s
curl -fsSL --max-filesize 2097152 -o build/stories260K.gguf \
  https://huggingface.co/ggml-org/models-moved/resolve/fd8b140ebdb049a0c4f23c53c05aa986ae1c8e00/tinyllamas/stories260K.gguf
printf '%s  %s\n' 047bf46455a544931cff6fef14d7910154c56afbc23ab1c5e56a72e69912c04b build/stories260K.gguf | sha256sum -c
~~~

Com o serviço `dev` em execução, a cópia em `build/` está disponível para o container.

~~~bash
docker compose exec -T dev make -s
docker compose exec -T dev /tmp/ramvex-build/ramvex detokenize build/stories260K.gguf 1 403 407 261 378 2
~~~

A saída é `Once upon a time`. No host, o mesmo comando é `./build/ramvex detokenize build/stories260K.gguf 1 403 407 261 378 2`. A CLI escreve os bytes sem adicionar quebra de linha. O código de saída é `0` no sucesso, `2` no uso incorreto ou se um ID tiver sintaxe inválida e `1` para erro de arquivo, vocabulário, ID fora da faixa ou E/S.

## Codificar texto em IDs

~~~bash
docker compose exec -T dev /tmp/ramvex-build/ramvex tokenize build/stories260K.gguf "Once upon a time"
~~~

A saída é `403 407 261 378`. Os IDs aparecem em uma linha, separados por espaços. A CLI aceita um argumento de texto UTF-8 e deixa BOS e EOS a cargo do chamador.

O codificador segue a normalização identity de Stories260K. Remove espaços ASCII nas extremidades, comprime os espaços internos e acrescenta o marcador `▁` no início do texto normalizado. BPE funde o par adjacente com maior score e escolhe o par mais à esquerda no empate. Caracteres fora do vocabulário são representados pelas peças de byte disponíveis. Texto vazio ou formado apenas por espaços retorna zero IDs. UTF-8 inválido, metadados incompatíveis e peças de byte ausentes retornam erro. [Treinamento do tokenizer](https://github.com/karpathy/llama2.c/blob/master/tinystories.py#L840) · [BPE do SentencePiece](https://github.com/google/sentencepiece/blob/master/src/bpe_model.cc)

Além dos arrays de peças e tipos, a codificação exige `tokenizer.ggml.scores` com valores FP32 finitos e a mesma contagem de IDs. A implementação escalar procura as peças no índice e percorre os candidatos em cada fusão.

## Converter IDs em texto

O leitor exige `tokenizer.ggml.tokens` como array de strings e `tokenizer.ggml.token_type` como array de `int32` com a mesma contagem. O índice empresta as strings do mapa. A conversão omite tokens de controle, usa ` ⁇ ` para o token desconhecido, remove um único `▁` inicial e converte os demais marcadores em espaços. Peças de byte `<0xHH>` produzem o byte indicado, inclusive NUL, sem correção de UTF-8. [Metadados GGUF](https://github.com/ggml-org/ggml/blob/master/docs/gguf.md#tokenizer) · [Símbolos SentencePiece](https://github.com/google/sentencepiece/blob/master/doc/options.md)

## ABI

| Função | Argumentos SysV AMD64 | Resultado |
|---|---|---|
| `spm_vocab_init` | `rdi` recebe um `SpmVocab` zerado e `rsi` um `GgufFile` mapeado. | Cria o índice de peças e retorna `0`. |
| `spm_vocab_special_tokens` | `rdi` recebe o índice e `rsi` um `SpmSpecialTokens` de saída. | Retorna `0` e os IDs BOS e EOS lidos dos metadados. Ambos precisam ser tokens de controle distintos e válidos. |
| `spm_detokenize` | `rdi` recebe o índice, `rsi` o vetor de IDs `uint64_t`, `rdx` a contagem, `rcx` a saída e `r8` a capacidade em bytes. | Retorna a quantidade de bytes escritos. Com `rcx` e `r8` zerados, mede a saída. |
| `spm_detokenize_continuation` | Mesmos argumentos de `spm_detokenize`. | Conserva o espaço do primeiro marcador ao converter uma continuação de texto. |
| `spm_tokenize_workspace_size` | `rdi` recebe o tamanho do texto em bytes. | Retorna quantos bytes livres na arena bastam para a codificação, incluindo alinhamento. |
| `spm_tokenize` | `rdi` recebe o índice, `rsi` o texto, `rdx` os bytes, `rcx` a saída de IDs `uint64_t`, `r8` a capacidade em IDs e `r9` a arena. | Retorna a quantidade de IDs. Com `rcx` e `r8` zerados, mede a saída. |
| `spm_vocab_destroy` | `rdi` recebe o índice. | Libera o índice e retorna `0`. Aceita um índice zerado. |

Descritores e IDs exigem alinhamento de oito bytes. A saída é uma região gravável separada e permanece intacta em caso de erro de conversão. O codificador exige uma arena exclusiva sem checkpoint ativo e restaura seu cursor após a chamada. A saída pode ocupar uma alocação feita antes do checkpoint da operação. As funções retornam `-errno` nas falhas, incluindo `-ENOSPC` para espaço insuficiente e `-EBUSY` quando a arena já tem checkpoint.

Leituras concorrentes podem compartilhar o índice e o mapa com arenas e saídas independentes. O chamador mantém o descritor GGUF e seu mapa estáveis, aguarda os leitores, libera o índice e fecha o GGUF nessa ordem. [Leitor GGUF](../models/gguf/README.md) · [Testes da Sprint 12](../../docs/SPRINTS.md#sprint-12--codificação-bpe-de-stories260k)
