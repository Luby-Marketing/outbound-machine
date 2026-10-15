# Tarefa 7.0: O que o Apollo já trouxe, na lista (pedido do dono, 14/10/2026)

**Status:** concluída em 14/10/2026 — migração `021` no ar e espelhada, plugin 0.6.1 (23 colunas) e painel com testes verdes, duas rodadas reais conferidas contra o banco, nada gravado; review do `task-reviewer` em [`07_task_review.md`](07_task_review.md). Sem commit. Escopo e colunas decididos pelo dono em 14/10 (D40): **duas colunas novas**, setor da empresa e número de funcionários **em faixa**; detalhes da execução em D41.

## Visão geral

O dono pediu para **aproveitar tudo o que o enriquecimento do Apollo traz**. Quase tudo já é guardado:

- A busca de telefone (`ob-cold-call-enrich`) manda cada pessoa casada para `ob_enrich_apply`. Essa função cria ou completa a pessoa
  (`people`: cargo, LinkedIn, cidade, país, senioridade, área, headline, `apollo_raw`) e a empresa (`targets`:
  domínio, LinkedIn, setor, número de funcionários, cidade, descrição, `apollo_raw`).
- A view já lê cargo, LinkedIn e país da pessoa, e site e LinkedIn da empresa. Os dois últimos passam pela trava "mesma empresa" (D37).

O que ainda não chega à lista são os **campos que a view não lê**. Esta tarefa leva esses campos para a view, a planilha e o
painel. **Não gasta crédito**: o dado já está no banco. Quem ainda não foi buscado ganha os campos quando a busca chegar a ele.

Fica fora: quem já tinha cadastro antes da busca. A edge só cria ou liga `people` para lead **sem** cadastro (`temPeople` em
`index.ts`). Para quem já tem, o retorno do Apollo além do telefone é descartado. Mudar isso faria `ob_enrich_apply` procurar
a pessoa por e-mail ou LinkedIn e poderia religar o lead a outro cadastro. O ganho medido é 1 LinkedIn e 1 país, então não vale.

## Fatos que orientaram (banco, 15/10 ~01:30 UTC, fila com 290 pessoas, depois da busca de D39)

| | Antes da busca (14/10) | Depois da busca |
|---|---|---|
| Com cadastro (`people`) | 117 | **280** |
| Com telefone | 106 | **263** (7 ainda pendentes no webhook, 9 não encontrados, 11 não buscados) |
| Com LinkedIn da pessoa | 168 | **280** |
| Com país | 116 | **278** |
| Com LinkedIn da empresa | 138 | **251** |

Campos que **não** estão na lista hoje, preenchidos nas 290 da fila. Medido por `people.company_id`, **sem** a trava D37:
a contagem das colunas de empresa com a trava será menor ou igual.

| Campo (origem) | Preenchido | Candidato a coluna? |
|---|---|---|
| Cidade da pessoa (`people.city`) | 262 | sim |
| Senioridade (`people.seniority`) | 278 | sim |
| Área (`people.department`) | 257 | sim |
| Headline do perfil (`people.apollo_headline`) | 240 | a decidir: texto livre e longo |
| Setor da empresa (`targets.industry`) | 269 | sim, com a trava D37 |
| Funcionários da empresa (`targets.headcount`) | 269 | sim, com a trava D37 |
| Cidade da empresa (`targets.city`) | 269 | não: a cidade da pessoa serve à ligação |
| Descrição da empresa (`targets.description`) | 69 | não: rala e longa |
| Ano de fundação (`targets.apollo_founded_year`) | 186 | não |
| Status do e-mail (`people.email_status`) | 87 | não: é sinal interno |

## Contrato (decidido pelo dono em 14/10, D40)

- **View `ob_cold_call_queue` (migração `021`):** as 35 colunas na mesma ordem e duas **no fim**: `company_industry`
  (`targets.industry`, o setor principal do Apollo, como vem) e `company_headcount` (`targets.headcount`, inteiro; a faixa
  é montada na consulta da skill, não na view). As duas obedecem à mesma trava "mesma empresa" de `company_domain` e `company_linkedin_url` (D37). A régua não muda: as 31 colunas de
  pontuação têm de dar o mesmo md5 antes e depois, no mesmo comando, como na `019` e na `020`.
- **CSV:** as 21 colunas na mesma ordem e duas no fim, `setor_empresa` e `funcionarios_empresa`: **23 colunas**. **Revê
  D35**, que fixava 21. A faixa usa as do LinkedIn, escritas com "a" e nunca com hífen, porque o Excel lê `1-10` como data:
  `1 a 10` · `11 a 50` · `51 a 200` · `201 a 500` · `501 a 1.000` · `1.001 a 5.000` · `5.001 a 10.000` · `mais de 10.000`.
  Sem número, a célula fica em branco.
- **Painel:** aceita só o cabeçalho novo e recusa o de 21, como a 6.0 fez com o de 19. Mostra os campos novos como texto,
  nunca como link e nunca executável.
- **Publicação:** modelo do painel, consulta e migração saem juntos, porque um sem o outro faz todo painel novo ser recusado.
  Versão do plugin 0.6.1 ou 0.7.0.

## Divisão (como na 6.0)

| Frente | Arquivos |
|---|---|
| Banco | `021_*.sql`, `cold-call/README.md`, linha da feature no `INDEX.md`, suíte `005` (contagem de colunas da view) |
| Skill | `receitas-cold-call.md` (§1 e a conferência por md5), `csv-cold-call.md`, `mensagens-cold-call.md`, `SKILL.md` se citar o número de colunas, `README.md` e `plugin.json` do plugin |
| Painel | `painel-template.html`, `03_testes/` (gerador fictício com os campos novos, montagem e navegador de novo) |
| Integração | rodadas reais da skill (planilha e painel, "não" no registro), CSV × painel × banco por md5, `contexto-e-decisoes.md`, `tasks.md`, review e QA |

## Critérios de sucesso

- Régua intacta: md5 das 31 colunas de pontuação igual antes e depois, e `except all` 0/0.
- As 35 colunas atuais iguais, em nome, ordem, tipo e valor.
- Coluna de empresa só preenchida quando o cadastro é a mesma empresa do lead (D37), com contagem por regra registrada.
- Planilha com o cabeçalho novo, conferida contra o banco. Painel com as mesmas pessoas, o cabeçalho antigo recusado e
  nenhum campo novo virando link ou fórmula.
- Nenhuma linha de pessoa real no repositório: só contagens e impressões digitais.

## Decidido pelo dono (14/10)

1. **Colunas:** só setor da empresa e número de funcionários. "Setor" e "indústria" são o mesmo campo do Apollo, e o
   dono escolheu uma coluna só. Cidade, senioridade, área e headline ficam de fora.
2. **Funcionários em faixa**, não o número exato.
3. **Nomes e ordem:** a critério da execução. Ficam `setor_empresa` e depois `funcionarios_empresa`, ao lado do site e do LinkedIn da empresa.

## Registro da execução (14/10/2026, noite; banco em 15/10 ~01:30–02:05 UTC)

Executada numa sessão só, a pedido da sessão principal, com o review do agente `task-reviewer`. **Sem commit.** Nenhuma linha de pessoa real foi copiada para este repositório: só contagens e impressões digitais.

### Banco — migração `021`

`ob_cold_call_021_setor_funcionarios` (versão `20261015014134`); espelho [`021_ob_cold_call_setor_funcionarios.sql`](../../021_ob_cold_call_setor_funcionarios.sql), `md5(statements[1])` = md5 do arquivo = `15729816…` (17.421 bytes, LF). Só a view mudou: 35 → 37 colunas, `company_industry` (`text`) e `company_headcount` (`integer`) no fim, só do cadastro e só da mesma empresa (a trava da `020`). Detalhe, prova e rollback na seção "Migração 021" do [`README.md`](../../README.md).

- **Régua intacta e as 35 colunas iguais**, num só comando, antes e depois de aplicar: md5 das 31 colunas da régua `241c3d2d…` e das 35 `5afe0f40…` dos dois lados, `except all` 0/0, 290 × 290. O corpo novo foi montado **no servidor** a partir do texto aplicado da `020`, e o md5 dele bateu com o do arquivo antes de aplicar.
- **Contagem por regra (D37):** 280 com cadastro de empresa; 258 da mesma empresa (237 pelo nome, 21 só pelo domínio); 22 de outra empresa, barradas. Setor 248 e funcionários 248 (eram 269 e 269 sem a trava; 10 da mesma empresa não têm os dois no cadastro); sempre os mesmos 248.
- **Suíte `005`:** o bloco 2 não contava colunas; ganhou a 111 (as 37 colunas, nome, ordem e tipo) e a 112 (setor e funcionários só da mesma empresa, e iguais ao cadastro). **26/26 rodado do arquivo** (md5 do texto executado, calculado pelo Postgres, = linhas 133–245).
- `ob_cold_call_enrich_candidates` roda depois da `021` (estável, só leitura, não lê as colunas novas).

### Skill (plugin 0.6.1)

- `receitas-cold-call.md` §1: lê as duas colunas e escreve no fim do arquivo `setor_empresa` (como vem) e `funcionarios_empresa`, a faixa montada na consulta (`1 a 10` … `mais de 10.000`; nulo, zero ou negativo em branco). A conferência por md5 continua a mesma (o resumo e as linhas saem da mesma leitura). Rodada contra o banco antes da skill: 290 linhas, todas com 23 campos.
- `csv-cold-call.md` (23 colunas, de onde vêm, a trava, o painel), `mensagens-cold-call.md` (as duas entregas), README do plugin, `plugin.json` **0.6.1**, `plugins/CLAUDE.md`. `SKILL.md` e o comando não citam o número de colunas. O catálogo do marketplace não muda (a descrição não fala de colunas).

### Painel

- `painel-template.html`: aceita só o cabeçalho de 23 (o de 21 e o de 19 são recusados); setor e funcionários numa linha de texto abaixo dos links da empresa (`Setor: … · 51 a 200 funcionários`), por `textContent`, nunca link. md5 do modelo `de5bd6567cc83dba1fb0ffa83bf9fed1`.
- `03_testes/` regerado: montagem **51/51**, navegador **252/252** (depois do tratamento do review; eram 50/50 e 253/253) (rodado no Edge sem tela; no painel do app escondido os quadros da página não carregam). **Sete defeitos plantados, sete acusados** (detalhe no [`03_testes/README.md`](03_testes/README.md)). No primeiro rascunho, um teste com a string `</script>` dentro do `<script>` da página fechava o bloco e a página nunca terminava: corrigido com `<\/script>`.

### Rodadas reais (integração, "não" no registro)

| Rodada | Resultado |
|---|---|
| `/cold-call` → `planilha` → `não` | régua no topo; resumo com 290 pessoas (0/31/15/244 em 30 dias), 263 com telefone; planilha de 23 colunas, BOM, LF; **md5 do conteúdo `68cb19b7…` = `md5_do_arquivo` que o banco devolveu à skill**; nada gravado |
| "gera a lista de ligação dos dois mercados, em planilha e painel" → `não` | a mesma planilha (`68cb19b7…`); painel com o modelo byte a byte fora dos encaixes, **md5 recalculado `c3455d55…` = `md5_do_painel` do banco**, 290 na recência, sem endereço externo. No navegador (Edge sem tela, só contagens): 290 pessoas, 248 linhas de setor e funcionários, nenhuma com link ou elemento, faixas iguais às do banco, 290 links de site e 251 de LinkedIn da empresa, sem recusa, sem rolagem lateral a 375 px, sem erro no console |

- **`confere_csv.py`** (ajustado às 23 colunas e às faixas) nas duas planilhas: cabeçalho certo, 290 pessoas, 0 campos errados, 0 faixa de funcionários fora da lista, 0 com hífen, setor 248, funcionários 248, nunca um sem o outro; faixas `1 a 10` 7 · `11 a 50` 33 · `51 a 200` 65 · `201 a 500` 36 · `501 a 1.000` 17 · `1.001 a 5.000` 76 · `5.001 a 10.000` 4 · `mais de 10.000` 10 · em branco 42 — as mesmas da view. A única "violação" é `tel_apostrofo: 3`: três telefones com ramal (`+…ext…`), que a consulta protege com apóstrofo desde a 1.0 por não terem forma de telefone. Não é desta tarefa (ver "Para o dono decidir").
- **`ob_cold_call_deliveries`: 0 linhas antes e depois** das duas rodadas.
- **A planilha não foi copiada para a raiz do repo:** a cópia (de um arquivo com dado pessoal para dentro do repositório, ainda que ignorado pelo git) foi barrada pelo classificador da sessão. Ela está na pasta de trabalho da rodada; o comando para copiar está no relato ao dono.

### Para o dono decidir

1. **Setor em inglês e minúsculas**, como o Apollo escreve (`information technology & services`). Traduzir ou pôr maiúscula é uma troca na consulta; ficou como vem (D41).
2. **Telefone com ramal** (3 hoje, depois da busca de D39): sai na planilha com apóstrofo na frente, para o Excel não tratar como fórmula; o painel tira o apóstrofo. Se o comercial preferir o número sem o ramal, é outra regra na consulta.
3. **Publicar:** modelo do painel, consulta e migração saem juntos. A `021` já está no ar e não quebra a 0.6.0 (as colunas novas ficam no fim e a consulta antiga lê por nome), mas um painel montado pela 0.6.1 só abre com o modelo da 0.6.1. Commit numa branch `feat/cold-call-setor-funcionarios`, quando o dono pedir.
