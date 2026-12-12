# Instruções obrigatórias para agentes
- Leia docs/ARCHITECTURE.md, MEMORY.md, COMMUNICATION.md, SPECULATION.md, ASSEMBLY_STANDARD.md, BENCHMARKS.md e ROADMAP.md antes de alterar código.
- Runtime próprio integralmente em Assembly NASM x86-64; kernels GPU em SPIR-V Assembly. Não introduza C/C++/Rust/Python no runtime. Make, ferramentas de build e scripts externos de teste são permitidos; não use llama.cpp como dependência.
- Vulkan via ABI SysV e loader externo; não contorne kernel, IOMMU ou drivers. Não assuma P2P, huge pages, filas independentes ou memória física contígua.
- Implemente uma tarefa pequena por vez. Teste limites, overflow, alinhamento, falhas de alocação, concorrência e sincronização. Não recicle buffers em voo.
- Priorize correção antes de velocidade; compare com referência escalar. Não invente resultados, referências ou suporte a hardware.
- Atualize roadmap [ ] / [-] / [x], registre comandos, resultados e limitações. Não marque concluído sem teste. Documentação e comentários em português; identificadores em inglês.
- Skills locais em .agents/skills/; leia SKILL.md pertinente. Se não houver descoberta automática, abra manualmente.
- Não baixe modelos grandes nem instale dependências sem autorização. Não publique código nem escolha licença definitiva sem aprovação.
