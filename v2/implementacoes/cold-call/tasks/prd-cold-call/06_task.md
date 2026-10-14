# Tarefa 6.0: Lista mais completa e régua à vista (pedido do dono, 14/10/2026)

**Status:** concluída em 14/10/2026 — executada por três agentes em paralelo (banco, skill, painel), com integração e review; o M1 do review foi decidido pelo dono e resolvido no bugfix do QA do mesmo dia (migração `020`, D37). Sem commit.

## Visão geral

Depois da tarefa 5.0, o dono pediu três mudanças:

1. **Aproveitar o que a busca e a base já trazem**, sem gastar crédito: o cargo e o LinkedIn da pessoa vinham só do cadastro do lead na campanha. Quando ele está vazio, passam a vir do cadastro da pessoa (`people`), que a busca de telefone já preenche com o retrato do Apollo.
2. **Site e LinkedIn da empresa na planilha** — "é o que vamos usar". O CSV passa de 19 para 21 colunas.
3. **A régua aparece logo que a skill é chamada**, com o que vale em cada janela (30, 14 e 7 dias).

Decisões D34 a D36 em [`contexto-e-decisoes.md`](contexto-e-decisoes.md).

## Fatos que orientaram (banco, 14/10, fila com 291 pessoas)

| Campo | Vazio hoje | Preenchível já, sem crédito | Depois da busca diária |
|---|---|---|---|
| Cargo | 9 | 9 (cadastro da pessoa) | — |
| LinkedIn da pessoa | 202 | ~53 (cadastro) + parte pelo lead | os outros 148 ainda não têm cadastro e estão na fila da busca (sem telefone) |
| País | 174 | — | já lido do cadastro; os 173 sem cadastro se preenchem quando a busca os alcançar |
| Site da empresa | — | domínio do lead em 245, cadastro da empresa em 118, e-mail corporativo como último recurso | — |
| LinkedIn da empresa | — | cadastro da empresa em 115, lead em 31 | os que a busca casar ganham o cadastro da empresa |

## Contrato (fixado antes de dividir o trabalho)

- **View `ob_cold_call_queue` (migração `019`):** as colunas atuais na mesma ordem; `title` = lead → `people.role`; `linkedin_url` = lead → `variables.person linkedin url` → `people.linkedin_page`; colunas novas **no fim**: `company_domain` (só o domínio; lead `variables.domain` → `targets.domain` → domínio de `targets.url` → domínio do e-mail se não for provedor gratuito) e `company_linkedin_url` (URL; lead `variables.company linkedin url` → `targets.linkedin_page`). Regra: dado da campanha primeiro, o do cadastro só preenche vazio. A régua não muda.
- **CSV:** as 19 colunas na mesma ordem e duas no fim: `site_empresa`, `linkedin_empresa` (21).
- **Painel:** aceita as 21 colunas e mostra site e LinkedIn da empresa como links seguros.
- **Skill:** bloco `COMO-PONTUA` como primeira coisa de cada geração (exceto mercado inválido); o resumo não repete o bloco.

## Divisão

| Frente | Arquivos | Quem |
|---|---|---|
| Banco | `019_*.sql`, `cold-call/README.md`, linha da feature no `INDEX.md` | agente 1 |
| Skill | `SKILL.md`, `receitas-cold-call.md`, `csv-cold-call.md`, `mensagens-cold-call.md`, `commands/cold-call.md`, `README.md` do plugin | agente 2 |
| Painel | `painel-template.html`, `03_testes/` | agente 3 |
| Integração | rodadas reais da skill, conferência CSV × painel × banco, plano (`06_task.md`, `tasks.md`, contexto, TechSpec), review | sessão principal |

## Critérios de sucesso

- A régua (pontos, faixas, quem entra) é a mesma antes e depois: as colunas de pontuação da view são idênticas.
- Cargo e LinkedIn da pessoa só mudam onde estavam vazios.
- A planilha sai com 21 colunas, conferida contra o banco; o painel mostra as mesmas pessoas e os links novos sem executar nada.
- A primeira resposta da skill traz a régua com as três janelas.

## Registro da execução (14/10/2026)

Nenhuma linha de pessoa real foi copiada para este repositório: só contagens e impressões digitais.

### Banco — migração `019` (agente 1)

`ob_cold_call_019_lista_completa_campos` (versão `20261014181158`); espelho `019_ob_cold_call_lista_completa_campos.sql` idêntico ao texto aplicado (md5 `9459aabb…`, conferido também pela sessão principal). Só a view mudou; `security_invoker`, permissões e comentário iguais; 33 → 35 colunas, as 33 primeiras com nome, ordem e tipo de antes. Detalhe, prova e rollback na seção "Migração 019" do [`README.md`](../../README.md).

| | Antes | Depois |
|---|---|---|
| Sem cargo | 9 | **0** |
| Sem LinkedIn da pessoa | 202 | **122** (31 pelo lead, 49 pelo cadastro) |
| Com site da empresa | — | **291 de 291** (245 lead, 23 cadastro, 23 e-mail corporativo) |
| Com LinkedIn da empresa | — | **142** (31 lead, 111 cadastro) |

- **Régua intacta:** md5 das 31 colunas que não podiam mudar, view nova × view no ar no mesmo comando — iguais, `except all` 0/0, antes e depois de aplicar (repetido quando a fila mudou sozinha no meio).
- Cargo e LinkedIn da pessoa só mudaram onde estavam vazios (9 e 80 preenchimentos, nenhuma troca).
- RPC de candidatos idêntica antes e depois; leitura da view sem piora (~0,52–0,67 s).
- Valores novos (sessão principal, só contagem): site sempre só domínio; LinkedIns sempre em `linkedin.com`; nada começando com caractere de fórmula; **todos os LinkedIns vêm em `http://`** (formato do export do Apollo).

### Skill (agente 2 + integração)

- Bloco `COMO-PONTUA` com o texto aprovado + as janelas; uma correção de fato: **clique automático também não conta** (a régua aplica o filtro de robô aos cliques).
- **Primeira versão falhou numa rodada real:** "escreva o bloco antes de disparar a leitura" — a sessão foi direto para a leitura e o bloco não saiu; como os cortes tinham saído dos rótulos da tabela, o resumo ficou sem régua. **Corrigido** (sessão principal): o bloco **abre a primeira resposta**, acima do resumo, em toda geração, inclusive mercado vazio e fila vazia. Validado em três rodadas (EUA, Brasil vazio, os dois mercados).
- CSV com 21 colunas: `site_empresa` e `linkedin_empresa` no fim; `csv-cold-call.md`, mensagens de entrega, comando e README do plugin atualizados.

### Painel (agente 3)

- Aceita só o cabeçalho de 21 (o de 19 é recusado, com justificativa no `03_testes/README.md`); site vira link só se for domínio puro (`https://<domínio>/`); LinkedIn da empresa vira link com `http` ou `https` em `linkedin.com`, sempre com `href` em `https` (corrigido depois da medição dos `http://` reais).
- Testes fictícios: montagem **49/49**, navegador **231/231**, **9 defeitos plantados acusados**. md5 do modelo `a7347c29…`.

### Rodadas reais (integração)

| Rodada | Resultado |
|---|---|
| `/cold-call` → planilha | 21 colunas, md5 = banco; cargo em 291, LinkedIn da pessoa em 169, site em 291 (só domínio), LinkedIn da empresa em 142. *Nesta rodada, com o texto antigo, a régua não saiu — ver acima* |
| `/cold-call us` | régua no topo da primeira resposta |
| `/cold-call br` | régua no topo e a mensagem de mercado vazio |
| "gera a lista de ligação dos dois mercados, em planilha e painel" → "não" | régua no topo; planilha (md5 `cbec682e…`) e painel (`948f4fe1…`) iguais ao banco; nada gravado. **Painel real no navegador:** 290 links de site, 142 de LinkedIn da empresa (todos `https`), 169 de LinkedIn da pessoa, sem recusa, sem rolagem lateral. Esta é a lista entregue ao dono, na raiz do repo (ignorada pelo git) |

### Para o dono decidir

1. **LinkedIn da pessoa em `http://`:** o painel já transforma em link, mas leva o endereço como veio (166 em `http://`); o da empresa sai em `https`. Uniformizar é uma troca pequena no modelo.
2. **Cortes das faixas fora dos rótulos da tabela do resumo:** o agente da skill tirou "(5 pontos ou mais)" etc. dos rótulos, porque agora estão no bloco da régua, logo acima. Voltar é uma linha.
3. **A régua tem cópias:** a consulta (cortes) e o bloco `COMO-PONTUA`; e a lista de provedores de e-mail gratuito está copiada na view (vem de `ob_enrich_candidates`). Se mudarem lá, mudam aqui.
4. **31 leads da fila têm a chave `do not call` nas variáveis** do export do Apollo (valores não lidos). A lista não a usa hoje.
5. **Publicar:** o modelo do painel e a consulta de 21 colunas têm de sair juntos (um sem o outro faz todo painel novo ser recusado); e a skill nova depende da `019`, que já está no ar.

### Fechamento (14/10/2026, depois do QA)

O QA de 14/10 ([`qa_report.md`](qa_report.md)) passou os 10 RF da v1 e reprovou a publicação por cinco bugs ([`bugs.md`](bugs.md)) e por esta tarefa não estar fechada. O bugfix do mesmo dia:

- **M1 do review → BUG-01:** o dono escolheu a trava no banco. Migração `020` (`ob_cold_call_020_site_mesma_empresa`): site e LinkedIn da empresa só vêm do cadastro quando ele é a mesma empresa do lead; o domínio do e-mail corporativo passa para antes do cadastro. Régua intacta (md5 das 31 colunas igual antes e depois, num só comando); 3 sites e 3 LinkedIns de empresa mudaram. D37. Detalhe e rollback na seção "Migração 020" do [`README.md`](../../README.md).
- **m1 do review → BUG-04:** `SKILL.md` diz agora que `ARGUMENTO-INVALIDO` e `FILA-INDISPONIVEL` são as duas mensagens sem o `COMO-PONTUA`.
- **`COMO-PONTUA` reescrito em 2 de 3 rodadas → BUG-05:** o dono decidiu "sentido fixo, forma livre" (D38).
- **`03_testes/` → BUG-03:** regerado com o modelo atual (o LinkedIn da pessoa passou ao critério do da empresa no tratamento do m7): montagem 49/49, navegador 240/240.
- **Suíte da 1.0 → BUG-02:** o bloco 3 voltou a rodar do arquivo, 66/66 (também sobre a `020`).

O item 1 de "Para o dono decidir" ficou resolvido pelo m7 do review (o LinkedIn da pessoa sai sempre em `https` no painel).
