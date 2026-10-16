# Tarefa 4.0: `ob_cx_screen` — triagem determinística (supressões e marcas)

**Status:** ✅ concluída em 14–15/10/2026 (review em [`04_task_review.md`](04_task_review.md), tratado no mesmo dia).
Migrations `ob_cx_screen_v1`, `ob_cx_screen_v2_review`, `ob_cx_screen_v2_verdicts`; suítes `013` 15/15, `014` 6/6,
`015` 5/5, `006` 12/12; contratos CX-42…CX-48 no `../../README.md`. ⚠️ Pendências da dona (fora da autorização da
tarefa): parar a matrícula do colega da Luby na campanha pausada do Daniel; apagar `ob_cx_screen_verdicts_v1_obsoleta`
pelo SQL Editor; e as duas perguntas abertas (marca "provável" por nome do CX-48; "Luby Software do Brasil").

## Visão geral

A regra que decide **quem sai da rodada antes de gastar IA**: supressões do motor, a própria Luby, empresa bloqueada,
quem já foi abordado nesta oferta e quem não tem dado suficiente (RF-16/17). `ob_cx_screen(p_round_id)` é
determinística, idempotente, devolve `{aprovados, suprimidos, marcados, por_motivo}` e avança a rodada para `triada`
(decisão 12).

⚠️ **O corte por nota NÃO é desta tarefa** (decisão 21, correção do plano): `cut_score` compara contra uma nota que só
existe depois do `ob-cx-ai score`, então o corte vive na 5.0. Aqui só sai quem está suprimido — e é exatamente isso
que a decisão 3 da spec quer dizer com "a regra determinística corta, a IA só pontua quem sobrou".

**Nenhuma função viva é alterada** (decisão 10). O problema real é que `ob_eng_lead_suppression(p_lead_ids uuid[])` —
conferido no banco — lê `ob_leads` por `id`, e no momento da triagem o lead ainda não existe (ele nasce na carga,
7.0). A saída, sem refatorar nada em produção:

1. **Item que já tem linha em `ob_leads`** (casada por `linkedin_url` normalizado) → chama
   **`ob_eng_lead_suppression` como está**. Toda a regra de opt-out, bounce, não-contatar e já-respondeu continua com
   o dono único, sem cópia.
2. **Item que não tem linha em `ob_leads`** → não há o que suprimir por opt-out (as quatro fontes são todas por lead),
   e o que resta é a regra de **empresa**: lê `block_company` e os normalizadores `norm_name`/`norm_domain`
   **diretamente** — as mesmas fontes que o dono lê, não uma cópia da função dele.
3. **Suíte de paridade** sobre a população que **tem** lead: o veredito de empresa do caminho novo tem de ser igual ao
   do dono, linha a linha.

**O que isso custa, e está registrado:** o casamento de empresa passa a existir em dois lugares, e o que os mantém
honestos é a suíte de paridade. O caminho mais durável continua sendo dar uma segunda porta ao dono, e fica como
**dívida**, não como escopo.

<skills>
### Conformidade com skills

- **`outbound-campaigns:bloqueio-empresas`** — as 6 razões e os **dois níveis** de casamento (domínio = certeza,
  nome = provável). A regra não pode ser reinventada aqui.
- **`supabase-postgres-best-practices`** — função determinística, `security definer`, `search_path` fixo.
- **`supabase`** — `apply_migration`, `query_logs` (placar das suítes).
</skills>

<requirements>
- **Nada em produção muda.** `ob_eng_lead_suppression`, `ob_lead_opt_out` e as rotinas v1 ficam byte a byte como
  estão — logo **não há janela de manutenção** e as suítes `009`–`015` do v1 não precisam rodar.
- **O dono único é chamado, não copiado,** para todo item que tenha lead. A prioridade dele
  (`empresa_bloqueada > opt_out > ja_respondeu`, contrato #41) **não muda**.
- **`ja_respondeu` MARCA, não corta** (decisão 22, correção do plano): o RF-16 lista opt-out, descadastro,
  não-contatar, bounce, a própria Luby e empresa bloqueada — **não** "já respondeu". Cortar por isso tiraria da
  rodada justamente os contatos mais quentes da rede. Vai para a planilha como marca, junto de `em_campanha`, e a
  decisão é do usuário linha por linha.
- **Casamento sem e-mail é por NOME** — conexão de LinkedIn não traz e-mail, então o nível "provável" é o que vale, e
  ele depende de `company` **preenchida pelo enriquecimento** (3.0). ⚠️ Nunca usar `block_company.name_norm`: é `NULL`
  sempre que a empresa tem domínio (53 das 55 linhas bloqueadas, conferido em 14/10), e a consulta devolveria zero
  *parecendo* que ninguém está bloqueado.
- **A própria Luby não está em `block_company`** (conferido: zero linhas) ⇒ regra explícita por nome e domínio, senão
  colega entra na campanha. **Decisão em 4.1:** acrescentar a Luby ao `block_company` mudaria o comportamento de
  **todas as campanhas e da rotina v1** — é chamada da dona, não default técnico.
- **"Quem não tem lead não tem o que suprimir por opt-out" tem de ser provado, não suposto:** asserção explícita de
  que as quatro fontes são por lead. O casamento com lead existente é por `linkedin_url` **normalizado**, e a
  normalização tem de ser **a mesma** que o motor usa em `ob_is_suppressed`/`ob_leads` (barra final, `www`, prefixo de
  idioma, query string) — normalização própria aqui é um segundo espelho.
- **`em_campanha` marca, não remove** (RF-17): campanha e estado na linha.
- **`ja_abordado_nesta_oferta`** (decisão 11): ⚠️ **contrato CX-26** — toda rodada da mesma `offer_id` que não esteja
  `abortada`, com o item em `aprovado`, `copy_pronto` ou `carregado` (não só as anteriores carregadas: duas contas podem
  rodar a mesma oferta ao mesmo tempo). **Corta**,
  porque o RF-32 é explícito ("a mesma pessoa não entra duas vezes na mesma oferta").
- **Item sem empresa** depois do enriquecimento: decidir em 4.1 entre `sem_dado` (sai, RF-10) e seguir sem empresa.
  Sem empresa, o bloqueio não casa e a nota não tem o que afirmar — a sugestão é `sem_dado`.
- **A lista completa dos que saíram fica disponível a pedido** (RF-15): a função devolve contagem por motivo, e a
  lista nominal é consultável — é a 5.0 que a exporta.
- **Idempotência e determinismo:** rodar a triagem duas vezes dá o mesmo resultado, não reabre item removido pela
  revisão e não apaga marca de rodada anterior.
</requirements>

## Subtarefas

- [x] 4.1 Fixar com Karime: (a) Luby no `block_company` **ou** regra própria na triagem; (b) a posição dos motivos
  novos na prioridade; (c) o que fazer com item sem empresa. Registrar como contratos.
- [x] 4.2 Reler no banco a normalização canônica de `linkedin_url` usada pelo motor e reusá-la (não escrever outra).
- [x] 4.3 `ob_cx_screen`: casamento com lead existente, chamada ao dono único, regra de empresa para quem não tem
  lead, marcas (`ja_respondeu`, `em_campanha`), cortes (`empresa_bloqueada`, `luby`, opt-out,
  `ja_abordado_nesta_oferta`, `sem_dado`) e fase `triada`.
- [x] 4.4 **Suíte de paridade** do veredito de empresa contra `ob_eng_lead_suppression`, **na mesma população e no
  mesmo nível**: leads **sem e-mail** (onde o dono também casa por nome). ⚠️ Comparar nome × domínio passaria por
  motivo errado, e só há **6** positivos reais entre os 2.374 leads sem e-mail — então a suíte precisa de fixtures
  sintéticas em transação com `rollback` **e** de um mutante (alterar o nome em `block_company`) que prove que ela
  sabe falhar.
- [x] 4.5 Suíte de banco da tarefa (cada motivo, prioridade, normalização de URL, idempotência).
- [x] 4.6 Prova de que nada vivo mudou: `md5(prosrc)` do dono e das rotinas idêntico antes e depois, e
  `ob_tick(true, …)` com os mesmos contadores.
- [x] 4.7 Snapshots, `INDEX.md` e contratos no `conexoes/README.md` — incluindo a **dívida** da segunda porta.

## Detalhes de implementação

Ver `techspec.md` § "Sequenciamento → 4", § "Riscos conhecidos" (as três linhas de bloqueio, Luby e `company`
preenchida) e § "Abordagem de testes → caso 2". A regra de bloqueio em si está em
`../../../../../plugins/outbound-campaigns/skills/bloqueio-empresas/SKILL.md` § 4; o dono de "quem pediu para parar" é
`ob_lead_opt_out`, criado na tarefa 3.0 da `engajamento/`.

## Critérios de sucesso

- **Zero pessoa suprimida escapa** (RF-16) e **zero mensagem** para quem pediu para não ser contatado — provado por
  caso, não por amostra. ✅ *com um limite escrito (CX-48): opt-out só por e-mail, em lead sem LinkedIn, não alcança a
  conexão — hoje 32 leads assim, nenhum casando com a rede de teste.*
- A suíte de paridade mostra **veredito idêntico** ao do dono na população sem e-mail, e **falha** quando o mutante
  muda a regra.
- `ob_eng_lead_suppression` e as rotinas v1 saem da tarefa **byte a byte iguais** (md5 do `prosrc`).
- A Luby é cortada por nome mesmo sem e-mail; empresa bloqueada casa por nome quando não há e-mail e por domínio
  quando há.
- Quem **já respondeu** e quem **está em outra campanha** chegam à planilha **marcados**, não cortados.
- Pessoa abordada na mesma oferta numa rodada anterior é cortada com motivo próprio; na **outra** oferta, entra.
- Rodar a triagem duas vezes dá contagem idêntica; a soma de `por_motivo` + `aprovados` fecha com o total de itens.

## Testes da tarefa

- [x] **Testes unitários** — cada motivo isolado; a prioridade entre dois motivos simultâneos; Luby por nome e por
  domínio; `block_company` nos dois níveis; `linkedin_url` em suas variantes de escrita; item com lead × item sem
  lead; item sem empresa; marca que não corta; idempotência; item removido pela revisão que não reabre.
- [x] **Testes de integração** — a suíte de paridade com mutante (4.4); a prova de imutabilidade do vivo (4.6); suíte
  de blindagem de catálogo da função nova.
- [x] **Testes E2E** — não se aplica nesta tarefa.

## Arquivos relevantes

- `techspec.md` § "Sequenciamento" · § "Riscos conhecidos" · § "Abordagem de testes".
- `revisao-do-plano.md` — M6 (corte fora da triagem), M7 (paridade no nível certo), M8 (`ja_respondeu`).
- `../../../engajamento/021_ob_lead_opt_out.sql` — o dono de "quem pediu para parar", chamado como está.
- `../../../../../plugins/outbound-campaigns/skills/bloqueio-empresas/SKILL.md` — os dois níveis e as 6 razões.
- **Criados:** `../../013_ob_cx_screen.sql` (estado atual) + `../../013_ob_cx_screen.test.sql` · `../../014_ob_cx_screen_paridade.test.sql` · `../../015_ob_cx_screen_vivo.test.sql` · `../../016_ob_cx_screen_review.sql` (o delta do review). O `012` já era da 3.0.
