# Pesos em GGUF

O leitor mapeia arquivos regulares em somente leitura com `mmap(PROT_READ, MAP_PRIVATE)`. O escopo é GGUF v3 little-endian com tensores F32, F16, BF16, Q4_0, Q8_0, Q4_K, Q5_K e Q6_K de uma a quatro dimensões positivas. A abertura confere o cabeçalho, o tamanho dos campos, o alinhamento e os intervalos de dados. Os intervalos devem estar em ordem crescente de offset e separados. [Especificação GGUF](https://github.com/ggml-org/ggml/blob/master/docs/gguf.md) · [Tipos do GGML](https://github.com/ggml-org/ggml/blob/master/include/ggml.h)

| Função | Argumentos SysV AMD64 | Resultado |
|---|---|---|
| `gguf_map_fd` | `rdi` recebe um `GgufFile` zerado, `esi` recebe um descritor de arquivo legível. | Valida o arquivo e publica o mapa. O chamador mantém a posse do descritor de arquivo e pode fechá-lo após o retorno. |
| `gguf_map_metadata_fd` | Mesmos argumentos de `gguf_map_fd`. | Valida o cabeçalho e os metadados. Publica `data_offset = 0` e mantém disponível a consulta de metadados. As consultas de tensor retornam `-ENOTSUP`. |
| `gguf_tensor_at` | `rdi` recebe o `GgufFile`, `rsi` o índice a partir de zero e `rdx` um `GgufTensor` de saída. | Descreve nome, dimensões, tipo, tamanho em bytes e offset absoluto no arquivo. |
| `gguf_tensor_find` | `rdi` recebe o `GgufFile`, `rsi` os bytes do nome, `rdx` o comprimento e `rcx` um `GgufTensor` de saída. | Retorna o descritor do primeiro tensor com o nome completo. Nome ausente retorna `-ENOENT`. |
| `gguf_metadata_find` | `rdi` recebe o `GgufFile`, `rsi` os bytes da chave, `rdx` o comprimento e `rcx` um `GgufMetadata` de saída. | Expõe tipo e vista do payload. A chave ausente retorna `-ENOENT` e a repetida retorna `-EINVAL`. |
| `gguf_unmap` | `rdi` recebe o `GgufFile`. | Libera o mapa e zera o descritor. Aceita um descritor já zerado. |

Todos os descritores exigem alinhamento de oito bytes. As funções retornam `0` no sucesso. `-EINVAL` indica argumento inválido, estrutura truncada ou intervalo inválido. `-EOVERFLOW` indica overflow no tamanho ou no offset. `-ENOTSUP` indica versão, tipo de tensor ou profundidade fora do escopo. `-EBUSY` indica que o destino do mapeamento já está aberto. `-ENOENT` indica índice de tensor fora da faixa. Falhas de syscall propagam `-errno`.

`GgufFile.base + GgufTensor.file_offset` dá o endereço dos pesos no mapa. `GgufTensor.name` aponta para `name_length` bytes do arquivo. A busca por índice percorre o diretório de tensores até a entrada solicitada. As dimensões seguem a ordem do arquivo.

Q4_0 e Q8_0 exigem blocos inteiros de 32 elementos na primeira dimensão. Q4_K, Q5_K e Q6_K exigem blocos de 256. O descritor mantém a forma em elementos lógicos e calcula `length` em bytes. O kernel verifica valores não finitos ao calcular a projeção. [Contrato de matriz-vetor Q8_0](../../compute/cpu/scalar/README.md#pesos-gguf-q8_0) · [Inferência Qwen3](../qwen3/README.md)

O `general.alignment` usa um `uint32` positivo múltiplo de oito e, quando ausente, o leitor usa 32. Quando presente, `general.architecture` precisa ser uma string não vazia e ocorrer uma vez. `GgufFile.architecture` e `GgufFile.architecture_length` expõem uma vista dessa string no mapa e ficam zerados quando o campo está ausente. Os demais pares são percorridos pelos tipos e comprimentos. O limite para arrays aninhados é de oito níveis. [Especificação GGUF](https://github.com/ggml-org/ggml/blob/master/docs/gguf.md) · [Carregador do perfil `ramvex`](../dense/README.md#perfil-gguf-ramvex)

`GgufMetadata.bytes` aponta para `length` bytes do payload GGUF e exclui o campo de tipo. Para strings inclui o comprimento `uint64_t`. Para arrays inclui o tipo dos elementos e a contagem. O [leitor SentencePiece](../../tokenizer/README.md) usa essas vistas para acessar as peças.

O chamador mantém o arquivo estável durante toda a vida do mapa. Consultas concorrentes usam saídas independentes. Aguarde o fim dos leitores antes de chamar `gguf_unmap`, que invalida as vistas. No Linux, truncar um arquivo enquanto ele está mapeado pode gerar `SIGBUS` ao acessar a região afetada. [Manual do `mmap`](https://man7.org/linux/man-pages/man2/mmap.2.html)

## Inspecionar um GGUF

`ramvex gguf-info <modelo.gguf>` imprime o contador de tensores declarado no cabeçalho e os campos presentes entre `general.architecture`, `general.name`, `general.size_label`, `general.file_type`, `tokenizer.ggml.model` e `tokenizer.ggml.pre`. A inspeção lê GGUF v3 little-endian em modo somente leitura, inclusive quando o tipo dos pesos está fora do suporte de execução. A exibição limita cada valor textual a 256 bytes antes das reticências e substitui bytes fora do ASCII imprimível por `?`. [Metadados GGUF](https://github.com/ggml-org/ggml/blob/master/docs/gguf.md#standardized-key-value-pairs)

A compatibilidade de execução depende do perfil, da validação dos tensores e do tokenizer. `general.file_type` descreve o tipo predominante declarado pelo produtor, e arquivos podem misturar tipos por tensor.
