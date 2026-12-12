; Pesos FP32 de um bloco denso de referência, em ordem de linhas.
struc TransformerBlockF32
 .width: resq 1
 .hidden_width: resq 1
 .epsilon: resd 1
 .pad: resd 1
 .attention_norm: resq 1
 .feed_forward_norm: resq 1
 .wq: resq 1
 .wk: resq 1
 .wv: resq 1
 .wo: resq 1
 .w1: resq 1
 .w2: resq 1
endstruc
