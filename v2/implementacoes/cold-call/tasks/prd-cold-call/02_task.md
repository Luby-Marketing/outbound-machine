# Tarefa 2.0: Skill `/cold-call` no plugin — resumo, CSV e registro da lista

## Visão geral

Escrever a skill pura-prompt no plugin `outbound-campaigns`: ela lê a view, mostra o resumo em português, entrega a lista em CSV e, com o "sim" do operador, registra a lista como entregue. Ao fim desta tarefa o Marketing já consegue gerar e entregar a lista, com os telefones que existem hoje.

O painel entra na tarefa 3.0; aqui a entrega é só CSV e a skill ainda não pergunta o formato.

Atende O5 e os requisitos RF-02, RF-03, RF-04, RF-07 (gerar), RF-08 (parcial) e RF-11 do [PRD](prd.md).

<skills>
### Conformidade com skills

A pasta `.claude/skills` não existe neste repositório. Skills do ambiente que se aplicam:

- `skill-creator` — autoria do `SKILL.md`, descrição e gatilhos.
- `outbound-campaigns:motor-outbound-base` — carregada primeiro pela skill; regra de linguagem com o usuário.
</skills>

<requirements>
- Depende da tarefa 1.0 concluída.
- Skill fina: conhecimento comum fica em `motor-outbound-base`; sem caminho relativo entre skills.
- Carrega `motor-outbound-base` primeiro e segue a regra de linguagem: esconde a máquina (SQL, tabelas, `dry_run`), mostra a decisão.
- Uma única consulta de leitura, com colunas explícitas, sempre no projeto `pbvjsixlqnuzcnqahbxu`.
- Entrega todas as faixas; quem não tem telefone aparece com o campo em branco.
- A **única** escrita é a RPC de registro, e só depois do "sim". Sem o "sim", a lista vale como prévia.
- Nunca inventa o nome de quem opera: pergunta.
- Nunca chama o Apollo.
- A lista tem dado pessoal: o arquivo fica na pasta da sessão e a skill não sugere link público.
</requirements>

## Subtarefas

- [x] 2.1 `skills/lista-cold-call/SKILL.md`: descrição, gatilhos e fluxo da conversa. *(A pasta não se chama `cold-call`: skill e comando com o mesmo nome se sombreiam — ver o review.)*
- [x] 2.2 `skills/lista-cold-call/references/`: consulta de leitura, contrato do CSV e mensagens em português.
- [x] 2.3 `commands/cold-call.md`, com o argumento opcional de mercado (`br` ou `us`).
- [x] 2.4 Resumo ao operador: pessoas por faixa e janela, por mercado, novas, que subiram de faixa, com telefone, aguardando telefone e com nota.
- [x] 2.5 Avisos fixos do resumo: a nota de HubSpot cobre pouco; "antigo" não significa "já ligado".
- [x] 2.6 Entrega em CSV conforme o contrato.
- [x] 2.7 Registro da lista: pergunta final, nome de quem opera, rótulo do lote e chamada da RPC.
- [x] 2.8 Casos de borda: view vazia ou inexistente, mercado sem ninguém, argumento inválido. *(Exercitados em rodada real: mercado sem ninguém e argumento inválido. View vazia e inexistente estão cobertas por mensagem e por leitura, sem rodada.)*
- [x] 2.9 Rodar os testes desta tarefa. *(Unitários e de integração rodados; planilha validada pelo dono em 13/10/2026.)*

## Detalhes de implementação

Ver na [TechSpec](techspec.md):

- "Principais interfaces" — a consulta de leitura, a ordenação, a assinatura da RPC e o contrato da skill.
- "Modelos de dados › CSV" — nome do arquivo, codificação e colunas.
- "Principais decisões" 6, 8 e 9 — telefone em branco, skill fina e registro de entrega.
- "Riscos conhecidos" — o que a skill precisa dizer ao operador.

O padrão de skill e comando do plugin está nos arquivos existentes de `outbound-campaigns` (por exemplo `commands/bloqueio.md` e `skills/bloqueio-empresas/SKILL.md`).

## Critérios de sucesso

- `/cold-call`, `/cold-call br` e `/cold-call us` funcionam, e os totais do resumo são iguais aos da view.
- O CSV segue o contrato: nome, codificação, ordem das colunas e uma linha por pessoa.
- Recusar o registro não grava nada; aceitar grava exatamente as pessoas entregues.
- Na geração seguinte, quem foi registrado aparece como antigo, com a data.
- Nenhuma mensagem ao operador expõe SQL, nome de tabela ou termo interno.
- Pedidos de status de campanha, bloqueio ou criação de campanha **não** disparam esta skill.

## Testes da tarefa

- [x] Testes unitários — conferências sobre o que a skill produz:
  - CSV: cabeçalho na ordem do contrato, codificação, número de linhas igual ao da view para o mercado, telefone sem apóstrofo, telefone em branco aceito;
  - gatilhos: frases que devem disparar ("gerar a lista de ligação", "quem ligar hoje no BR") e frases que não devem ("como está a campanha X", "bloquear a empresa Y");
  - casos de borda da subtarefa 2.8.
- [x] Testes de integração — contra o banco, carregando o plugin localmente (`claude --plugin-dir`):
  - as três chamadas (geral, BR, US) com conferência dos totais do resumo;
  - registro recusado: contagem de `ob_cold_call_deliveries` inalterada;
  - registro aceito com um lote de teste identificado: linhas gravadas iguais às entregues; nova geração mostra essas pessoas como antigas; lote de teste removido ao final.
- [x] Testes E2E — uma geração completa em CSV, do comando ao arquivo, lida por alguém do Marketing. A matriz completa fica na tarefa 5.0. **Planilha dada como validada pelo dono em 13/10/2026.**

### Registro da execução (13/10/2026)

Rodadas reais com o plugin carregado do repositório local (`claude -p --plugin-dir`), contra o banco `pbvjsixlqnuzcnqahbxu`. A fila tinha 302 pessoas, todas do mercado US. Foram duas levas: a primeira antes do review ([02_task_review.md](02_task_review.md)) e a segunda depois das correções.

**Primeira leva**

| Teste | Resultado |
|---|---|
| Gatilhos que não devem disparar: "como está a campanha Squads US?", "bloquear a empresa Acme Teste", "quero criar uma campanha de e-mail para CTOs nos EUA" | 3 de 3 caíram nas skills de status, bloqueio e criação |
| Gatilhos que devem disparar: "gerar a lista de ligação", "quem ligar hoje no BR?", "o comercial pediu os leads mais quentes dessa semana pra ligar" | 3 de 3 **escolheram** a skill, mas nenhum carregou o `SKILL.md`: skill e comando tinham o mesmo nome e o gatilho recebia o texto do comando. **Defeito crítico achado no review**, corrigido renomeando a skill |
| `/cold-call` (geral) e `/cold-call us` | uma leitura, nenhuma escrita; resumo igual ao da view (302 pessoas: 32 ligar, 16 aquecer, 254 cadência; 121 com sinal em 14 dias, 81 em 7; 41 com telefone); os dois arquivos idênticos byte a byte |
| `/cold-call br` | mensagem de mercado vazio, com as 302 pessoas dos EUA oferecidas; sem planilha e sem pergunta de registro |
| `/cold-call mx` | pergunta o mercado; nenhuma consulta ao banco |
| CSV (22 conferências por arquivo, 3 arquivos) | todas passam: nome do arquivo, UTF-8 com BOM, cabeçalho na ordem do contrato, 302 linhas com 19 campos, telefone sem apóstrofo, 261 telefones em branco aceitos, faixa coerente com os pontos, ordenação. Impressão digital do arquivo igual à calculada no banco |
| Registro recusado ("não") | nenhuma chamada ao banco; `ob_cold_call_deliveries` seguiu com 0 linhas |
| "sim" sem nome | a skill perguntou quem opera e não gravou nada |
| Registro aceito, lote de teste `zz-teste-tarefa-2-0` | conferência e gravação em duas chamadas; 302 linhas gravadas, as mesmas 302 pessoas enviadas |
| Geração seguinte | 302 pessoas como antigas, com a data 13/10/2026 e a faixa anterior |

**Segunda leva, depois das correções do review**

| Teste | Resultado |
|---|---|
| Gatilho em linguagem natural ("gerar a lista de ligação", "quem ligar hoje no BR?", "o comercial pediu os leads mais quentes…", "quem engajou… leads quentes pro SDR") | 4 de 4 carregaram o `SKILL.md` (a resposta da ferramenta começa por "Base directory for this skill") e, em seguida, a skill-base |
| Gatilhos que não devem disparar ("quem abriu os e-mails da campanha Squads US?", "como está a campanha…", "me passa o report da campanha…", "bloquear a empresa…", "quero aquecer os leads… no LinkedIn") | 5 de 5 foram para outras skills |
| "quem ligar hoje no BR?" de ponta a ponta | uma leitura; mensagem de mercado vazio |
| `/cold-call us` completo | uma leitura; resumo com a porcentagem com telefone (14%); CSV com as 22 conferências e a impressão digital igual à do banco |
| Registro com a conferência dos identificadores, lote `zz-teste-tarefa-2-0-b` | as duas chamadas devolveram identificadores conferidos; 302 gravadas, nenhuma fora da fila; data já em horário de Brasília |
| Identificador com um caractere trocado (direto no banco, em modo de conferência) | a conferência acusa e a função de registro **não é chamada** |
| Limpeza | os dois lotes de teste (604 linhas) foram removidos; `ob_cold_call_deliveries` voltou a 0 e a fila a 302 novos |
| Termos internos no texto ao operador | nenhum, em todas as respostas das rodadas por comando e da rodada por gatilho da segunda leva |

O que **não** foi feito aqui:

- **A leitura da planilha por uma pessoa não foi observada nestas rodadas.** O dono deu a planilha como validada em 13/10/2026, depois de confirmar o separador `;` e as datas em `DD/MM/AAAA` (D22).
- **Caminhos que a fila de hoje não exercita:** mercado BR com gente, pessoa que subiu de faixa, nota de bloqueio, mercado ambíguo, busca de telefone em andamento ou sem resultado, leitura em partes, fila vazia e fila inexistente, banco sem permissão de escrita, rótulo repetido. As mensagens e a consulta cobrem esses casos, mas nenhum apareceu numa rodada real.
- **Conferência sem terminal** (só pela contagem de linhas): todas as rodadas tinham terminal.
- **Depois da segunda leva** só a descrição da skill foi encurtada; dois gatilhos foram refeitos em seguida (um que deve disparar, um que não deve) e saíram corretos.

## Arquivos relevantes

- [techspec.md](techspec.md), [prd.md](prd.md)
- `outbound_machine/plugins/outbound-campaigns/skills/lista-cold-call/SKILL.md` — criado
- `outbound_machine/plugins/outbound-campaigns/skills/lista-cold-call/references/` — criado (`receitas-cold-call.md`, `csv-cold-call.md`, `mensagens-cold-call.md`)
- `outbound_machine/plugins/outbound-campaigns/commands/cold-call.md` — criado
- [02_task_review.md](02_task_review.md) — review e tratamento dos achados
- `outbound_machine/plugins/outbound-campaigns/skills/motor-outbound-base/references/como-falar-com-usuario.md` — regra de linguagem
- `outbound_machine/plugins/outbound-campaigns/README.md` — como carregar o plugin localmente
