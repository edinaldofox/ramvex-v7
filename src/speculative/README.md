# Especulação

O [cache KV transacional](../memory/core/README.md#cache-kv-de-cpu) permite abrir um checkpoint, anexar pares provisórios, confirmar um prefixo aceito ou descartar todo o rascunho. O verificador fornece a quantidade aceita ao cache.

## Geração com rascunho automático

Use `--draft-window` no comando de texto com uma janela de até oito candidatos. O valor `0` seleciona a geração convencional e é o padrão.

~~~bash
docker compose exec -T dev /tmp/ramvex-build/ramvex stories-complete \
  build/stories260K.gguf 12 "Once upon a time. Once upon a time. Once upon" --draft-window 8
~~~

O resultado é ` a time, there was a little girl named Lily`, com o espaço inicial preservado. O proponente procura o maior sufixo de até quatro IDs no histórico confirmado, escolhe a ocorrência anterior mais recente e copia os IDs que vieram depois. Em caso de janela vazia ou falha de cálculo com rollback concluído, a rodada usa a previsão greedy confirmada. [Proposição por n-gramas](https://huggingface.co/docs/transformers/main/assisted_decoding#prompt-lookup-decoding)

## Janela adaptativa

Passe `--draft-window auto` para iniciar com um candidato e aumentar a janela em uma posição a cada bloco cheio aceito, até oito. Quando só parte do bloco é aceita, o próximo limite acompanha o tamanho do prefixo aceito. A previsão de maior logit do prefixo serve para decidir se vale iniciar a verificação. Uma divergência no primeiro ID, rejeição total ou rollback faz a próxima tentativa começar com um candidato após quatro passos convencionais. [Política e medições](../../docs/SPECULATION.md#janela-adaptativa)

## Amostragem com semente

`--sample-seed` ativa a amostragem em CPU, com temperatura fixa 1. A semente aceita inteiros de 0 a 18.446.744.073.709.551.615. Use `--draft-window 0` para sortear diretamente do alvo ou uma janela de 1 a 8 ou `auto` para habilitar o rascunho. O modo padrão é greedy.

~~~bash
docker compose exec -T dev /tmp/ramvex-build/ramvex stories-complete \
  build/stories260K.gguf 14 "Once upon a time. Once upon a time. Once upon" --sample-seed 17 --draft-window 8
~~~

O exemplo produz ` a time, in a big house, there lived a`, com o espaço inicial preservado. A geração para no EOS ou no limite de tokens ou de contexto. O resíduo corrige uma rejeição e a aceitação de todo o rascunho produz um sorteio adicional do alvo. Quando o rascunho fica vazio ou a transação falha com rollback concluído, o próximo ID vem de um sorteio direto do alvo. [Distribuição e precisão](../../docs/SPECULATION.md#amostragem-especulativa-de-stories260k)

## Uma rodada com Stories260K

Com o GGUF em `build/stories260K.gguf` e o serviço `dev` em execução, passe os IDs do prefixo à esquerda de `--` e os candidatos à direita. [Preparar o GGUF](../tokenizer/README.md)

~~~bash
docker compose exec -T dev make -s
docker compose exec -T dev /tmp/ramvex-build/ramvex stories-verify \
  build/stories260K.gguf 1 -- 403 407 0 378
~~~

A CLI emite `403`, `407` e `261`, um ID por linha. Os dois primeiros candidatos coincidem com a previsão greedy. O último ID corrige o candidato `0`. Com aceitação total, o último ID é o token extra previsto pelo alvo. O comando também imprime o EOS quando ele for o próximo ID.

O rascunho pode estar vazio, caso em que sai apenas o próximo ID do prefixo. O EOS lido do GGUF encerra o trecho de candidatos avaliado. A CLI exige um prefixo com pelo menos um ID. Os candidatos avaliáveis junto ao prefixo devem caber nas 128 posições de [Stories260K](../models/stories260k/README.md). Janelas acima de oito candidatos são divididas em blocos sob o mesmo checkpoint.

## ABI do verificador

`stories_verify_greedy` recebe a sessão em `rdi`, os IDs candidatos `uint64_t` em `rsi`, a contagem em `rdx`, o EOS em `rcx` e um `StoriesVerification` em `r8`. A sessão deve ter a previsão do prefixo confirmado, gravada pelo prefill ou por um passo com logits. Uma sessão por worker detém posse exclusiva do checkpoint e de suas arenas.

O resultado contém a quantidade de candidatos confirmados e o próximo ID. A correção, o token extra e o EOS são devolvidos sem ocupar uma posição. O chamador pode consumir a correção ou o token extra com `stories_decode_step` para preparar a próxima rodada. Em caso de erro, o prefixo, a previsão confirmada e a saída são preservados. [Invariantes e rollout](../../docs/SPECULATION.md#verificação-greedy-de-stories260k)

A verificação percorre as posições em ordem causal dentro de cada camada. Os blocos reaproveitam a arena de computação da sessão e as projeções usam o kernel matriz-vetor escalar.

`stories_verify_sample` recebe a sessão em `rdi`, os candidatos `uint64_t` em `rsi`, a contagem de 0 a 8 em `rdx`, o EOS em `rcx`, um `StoriesSampler` em `r8` e um `StoriesVerification` em `r9`. O sampler contém a semente e os logits produzidos pelo prefill ou pelo último passo confirmado. A API atualiza a semente e os logits do prefixo aceito e devolve o próximo ID sorteado. Em caso de erro, o cache confirmado, a semente, os logits e a saída são preservados. O chamador tem posse exclusiva da sessão, do sampler e da saída.

`stories_generate_greedy` e `stories_generate_sample` recebem a janela em `r9`, com `STORIES_WINDOW_AUTO` para o modo adaptativo. O benchmark usa `stories_generate_profile` com o mesmo gerador. O sétimo argumento, na pilha, recebe um `StoriesSampler` ou zero para greedy. O oitavo recebe uma saída `StoriesGenerationStats` alinhada a oito bytes e separada da sessão, modelo, histórico e sampler. A saída é preenchida no sucesso.

O teste `kv_speculation_test` cobre a transação isolada em um vocabulário sintético. A [Sprint 16](../../docs/SPRINTS.md#sprint-16--rascunho-automático-e-verificação-em-lote) registra a comparação de IDs e pares K/V de Stories260K com e sem rascunho.
