# Fundação do runtime

## Recursos da CPU

`ramvex cpu-info` informa se AVX, AVX2 e FMA estão disponíveis para a thread. O formato é `avx=0|1`, `avx2=0|1` e `fma=0|1`, um campo por linha.

~~~bash
make -s
./build/ramvex cpu-info
~~~

`cpu_detect_features` recebe zero argumentos e devolve em `EAX` os bits definidos em [`include/cpu_features.inc`](../../include/cpu_features.inc). A rotina preserva os registradores não voláteis da ABI SysV AMD64. A detecção é local à thread e independe de estado global.

| Bit | Recurso utilizável | Condição |
|---:|---|---|
| 0 | AVX | A folha 1 anuncia AVX, XSAVE e OSXSAVE. `XGETBV(0)` confirma os estados XMM e YMM em `XCR0`. |
| 1 | AVX2 | AVX está utilizável e a folha 7, subfolha 0, anuncia AVX2. |
| 2 | FMA | AVX está utilizável e a folha 1 anuncia FMA de três operandos. |

A folha 0 delimita as folhas básicas consultáveis. Cada kernel vetorial deve exigir todos os bits de que precisa e usar a implementação escalar quando algum faltar. Trabalhadores com afinidade a CPUs de capacidades diferentes devem usar a interseção das capacidades permitidas ou sondar e executar sob afinidade a um conjunto uniforme. [Manual Intel, capítulo 14](https://cdrdv2-public.intel.com/843827/253665-sdm-vol-1-dec-24.pdf#page=359)
