<div align="center">

# FSM × BT × GOAP × PAL2v

### Análise Comparativa de Arquiteturas de Inteligência Artificial<br/>para Tomada de Decisão de NPCs em Jogos Digitais

Projeto Final de Ciência da Computação · PUC-Rio · 2026

![Godot](https://img.shields.io/badge/Godot-4.6-478CBF?logo=godotengine&logoColor=white)
![GDScript](https://img.shields.io/badge/linguagem-GDScript-355570)
![Execução](https://img.shields.io/badge/execu%C3%A7%C3%A3o-headless-6B7280)
![Experimentos](https://img.shields.io/badge/experimentos-1.750%20execu%C3%A7%C3%B5es-D97706)

[Sobre](#sobre) ·
[Arquiteturas](#as-arquiteturas) ·
[Método](#como-a-comparação-foi-feita) ·
[Resultados](#resultados)

</div>

---

## Sobre

Um NPC precisa decidir o tempo todo: atacar, curar, recuar, abrir uma jaula, resgatar alguém. Este trabalho responde à pergunta:

> Como FSM, BT, GOAP e PAL2v se diferenciam em desempenho, custo computacional e facilidade de expansão quando executadas sob as mesmas regras e nos mesmos cenários?

Para isso, a plataforma simula um RPG simplificado em que três NPCs (**guerreiro**, **arqueiro** e **clérigo**) cumprem missões de combate, cura e resgate. Todas as arquiteturas compartilham o mundo, a percepção e a execução das ações. **Só muda quem decide.**

```mermaid
flowchart LR
    W[("Mundo<br/>WorldState")] --> P["Percepção<br/>WorldSnapshot"]
    P --> C{{"Controlador<br/>FSM · BT · GOAP · PAL2v"}}
    C -- Decision --> E["Executor<br/>ActionExecutor"]
    E --> W
```

Cada agente decide a cada **0,2 s**, e cada missão dura no máximo **60 s**.

## As arquiteturas

| Arquitetura | Como decide |
|---|---|
| **FSM** (Máquina de Estados Finitos) | Estados e transições explícitas |
| **BT** (Árvore de Comportamento) | Seletores e sequências organizados em árvore |
| **GOAP** (Planejamento Orientado a Objetivos) | Busca com A\* uma sequência de ações que atinja o objetivo |
| **PAL2v** (Lógica Paraconsistente Anotada) | Pesa evidências a favor e contra cada par (tarefa, alvo) |
| **PAL2v sem PAN** | Mesmas evidências, sem a correção do Para-Analisador |

### O controlador PAL2v

Para cada opção, o controlador junta a evidência **favorável** (μ, média das fontes) e a **contrária** (λ, a fonte mais forte, para que um risco sério nunca se dilua na média). Um ataque, por exemplo, pesa a favor a ameaça e o objetivo, e contra a exposição e o custo.

```text
Grau de certeza             Gc  = μ − λ
Grau de contradição         Gct = μ + λ − 1
Distância ao vértice        d   = √((1 − |Gc|)² + Gct²)
Grau de certeza real        Gcr = ±(1 − d), com o sinal de Gc   (0 se d > 1)
Evidência resultante        μER = (Gcr + 1) / 2
```

A opção com o maior **μER** vence. A variante *sem PAN* usa direto `(Gc + 1) / 2`.

## Como a comparação foi feita

| Procedimento | O que mede | Base |
|---|---|---|
| **Benchmark por cenário** | 20 cenários de controle reativo, tática e estratégia | Uriarte e Ontañón (2015) |
| **Comparação estrutural** | Quanto a política muda a cada comportamento novo | Iovino et al. (2024) |
| **Avaliação multidimensional** | Reatividade, eficiência, segurança, correção, robustez, modularidade e interpretabilidade | Gugliermo et al. (2024) |
| **Complexidade progressiva** | 5 níveis de dificuldade, com 3 cenários cada | Este trabalho |

São 5 configurações × 35 cenários × 10 repetições = **1.750 execuções**, com sementes determinísticas: o mesmo cenário com a mesma semente produz a mesma partida.

# Resultados

| Métrica | FSM | BT | GOAP | PAL2v | PAL2v sem PAN |
|---|:---:|:---:|:---:|:---:|:---:|
| Vitórias no benchmark | 94,0% | 94,0% | 94,0% | **95,5%** | **95,5%** |
| Execuções sem perder agentes | 88,5% | 88,5% | 91,0% | **93,5%** | **93,5%** |
| Reação a perturbações | **0,26 s** | **0,26 s** | **0,26 s** | 1,60 s | 1,84 s |
| Tempo por decisão | 293 µs | **292 µs** | 398 µs | 450 µs | 460 µs |
| Edição por comportamento novo (GED, menor é melhor) | 29,75 | 13,50 | 22,75 | **11,75** | **11,75** |
| Objetivos concluídos no nível 5 | 55,3% | 51,1% | **85,1%** | 68,9% | 70,2% |

**Nenhuma arquitetura vence em tudo:**

- **BT e FSM** decidem mais barato e se comportaram igual em 89% das execuções do benchmark, mas a FSM é a mais trabalhosa de expandir.
- **GOAP** é o que melhor resiste quando há dependências, escassez e imprevistos ao mesmo tempo.
- **PAL2v** perde menos agentes e exige menos edição para crescer, em troca de reagir mais devagar e custar mais por decisão.
- A vantagem de segurança vem da **modelagem por evidências**, pois também aparece sem o Para-Analisador. A maior diferença entre as duas variantes está no nível 2, em que a versão sem PAN conclui só 66,7% dos objetivos.

> [!NOTE]
> São 10 repetições por cenário, sem testes de significância estatística. Leia as diferenças pequenas como tendências: os 95,5% contra 94,0%, por exemplo, são três vitórias em um único cenário. Os tempos por decisão dependem da máquina.

# Estrutura do projeto

```text
.
├── ai/
│   ├── common/        # interface dos controladores e catálogo de tarefas
│   ├── fsm/           # máquina de estados
│   ├── bt/            # árvore de comportamento
│   ├── goap/          # planejador e objetivos
│   └── pal2v/         # evidências, Para-Analisador e seleção
├── core/              # mundo, percepção, execução e avaliações
├── scenario/
│   ├── benchmark/     # 20 cenários em JSON
│   └── complexity/    # 15 cenários em 5 níveis
├── config/            # prioridades das tarefas e parâmetros da PAL2v
├── tests/             # verificações automatizadas
└── main.gd            # entrada pela linha de comando
```

# Referências principais

- URIARTE, A.; ONTAÑÓN, S. *A Benchmark for StarCraft Intelligent Agents*, 2015.
- IOVINO, M. et al. *Comparison between Behavior Trees and Finite State Machines*, 2024.
- GUGLIERMO, S. et al. *Evaluating behavior trees*, 2024.

# Autor

**Guilherme Ponce Alves Ofeiche** · [GitHub](https://github.com/GuilhermePonce)<br/>
Orientador: **Prof. Augusto Cesar Espíndola Baffa**<br/>
Departamento de Informática · PUC-Rio

