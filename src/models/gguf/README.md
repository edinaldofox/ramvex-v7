# Pesos em GGUF

O leitor inicial mapeia arquivos regulares em somente leitura com `mmap(PROT_READ, MAP_PRIVATE)`. O escopo é GGUF v3 little-endian com tensores FP32 e FP16 de uma a quatro dimensões positivas. A abertura confere o cabeçalho, o tamanho dos campos, o alinhamento e os intervalos de dados. Os intervalos devem estar em ordem crescente de offset e separados. O leitor usa os códigos de tipo e o layout definidos no formato. [Especificação GGUF](https://github.com/ggml-org/ggml/blob/master/docs/gguf.md) · [Tipos do GGML](https://github.com/ggml-org/ggml/blob/master/include/ggml.h)

| Função | Argumentos SysV AMD64 | Resultado |
|---|---|---|
| `gguf_map_fd` | `rdi` recebe um `GgufFile` zerado, `esi` recebe um descritor de arquivo legível. | Valida o arquivo e publica o mapa. O chamador mantém a posse do descritor de arquivo e pode fechá-lo após o retorno. |
| `gguf_tensor_at` | `rdi` recebe o `GgufFile`, `rsi` o índice a partir de zero e `rdx` um `GgufTensor` de saída. | Descreve nome, dimensões, tipo, tamanho em bytes e offset absoluto no arquivo. |
| `gguf_unmap` | `rdi` recebe o `GgufFile`. | Libera o mapa e zera o descritor. Aceita um descritor já zerado. |

Todos os descritores exigem alinhamento de oito bytes. As funções retornam `0` no sucesso. `-EINVAL` indica argumento inválido, estrutura truncada ou intervalo inválido. `-EOVERFLOW` indica overflow no tamanho ou no offset. `-ENOTSUP` indica versão, tipo de tensor ou profundidade fora do escopo. `-EBUSY` indica que o destino do mapeamento já está aberto. `-ENOENT` indica índice de tensor fora da faixa. Falhas de syscall propagam `-errno`.

`GgufFile.base + GgufTensor.file_offset` dá o endereço dos pesos no mapa. `GgufTensor.name` aponta para `name_length` bytes do arquivo. A busca por índice percorre o diretório de tensores até a entrada solicitada. As dimensões seguem a ordem do arquivo.

O `general.alignment` usa um `uint32` positivo múltiplo de oito e, quando ausente, o leitor usa 32. Quando presente, `general.architecture` precisa ser uma string não vazia e ocorrer uma vez. `GgufFile.architecture` e `GgufFile.architecture_length` expõem uma vista dessa string no mapa e ficam zerados quando o campo está ausente. Os demais pares são percorridos pelos tipos e comprimentos. O limite para arrays aninhados é de oito níveis. [Especificação GGUF](https://github.com/ggml-org/ggml/blob/master/docs/gguf.md) · [Carregador do perfil `ramvex`](../dense/README.md#perfil-gguf-ramvex)

O chamador mantém o arquivo estável durante toda a vida do mapa. Consultas concorrentes usam saídas independentes. Aguarde o fim dos leitores antes de chamar `gguf_unmap`, que invalida as vistas. No Linux, truncar um arquivo enquanto ele está mapeado pode gerar `SIGBUS` ao acessar a região afetada. [Manual do `mmap`](https://man7.org/linux/man-pages/man2/mmap.2.html)
