; A compilação sintética executa a rotina real com sondas controladas.
extern cpu_test_cpuid, cpu_test_xgetbv
%define cpuid call cpu_test_cpuid
%define xgetbv call cpu_test_xgetbv
