# Mensagens em pt-BR da rotina de engajamento (blocos canônicos)

Os textos que o usuário lê. **Reproduza o bloco, não improvise um do seu jeito** — cada um existe porque
uma frase errada aqui vira ato público e permanente, ou uma promessa que o produto não cumpre.

Ajuste os números e os nomes; **não corte as linhas marcadas com ⛔ obrigatório**.

## Regras de forma (valem para todos os blocos)
- Legível em **terminal**: texto e tabela simples, **sem depender de cor**. Emoji é enfeite, nunca o único
  portador de significado — todo estado vem **rotulado por escrito** ("parada", "no ar", "encerrada").
- **Números sempre com rótulo** ("14 pessoas", "3 de 7 dias"), nunca soltos.
- Erro é **claro e acionável**: o que houve, o que não aconteceu e qual é o próximo passo.

## Nunca diga / diga assim

| ⛔ Nunca | ✅ Diga |
|---|---|
| "dry-run", "simulação em modo seco" | "deixa eu simular / conferir antes" |
| "alvo", "target", "ledger", "registro de ações" | "as pessoas da rotina" / "o que já foi curtido" |
| "tick", "cron", "polling", "fila", "candidato" | "a rotina roda sozinha de tempos em tempos" |
| "RPC", "tabela", "coluna", `ob_eng_*` | (nada — é bastidor) |
| "desfazer", "reverter", "remover a curtida" *(como algo que você faz)* | "a remoção é manual, no LinkedIn, por esta lista" |
| "o alerta foi para o Discord" | (nada — é bastidor de operação) |
| "erro" para pessoa sem publicação / conta sem cota | "não havia publicação nova" / "atingiu o limite do dia" |

---

## `RESUMO-CARGA` — depois de simular a carga (Fase 5)

> Das **{entrada} pessoas**, **{criados} entram** na rotina. **{ja_no_alvo}** já estavam.
>
> **{suprimidos_total} ficaram de fora:**
> | Motivo | Pessoas |
> |---|---|
> | Empresa bloqueada | {empresa_bloqueada} |
> | Pediu para não receber | {opt_out} |
> | Já respondeu | {ja_respondeu} |
> | Sem LinkedIn na ficha | {sem_linkedin} |
> | Pessoa repetida na lista | {duplicado_pessoa} |
>
> **Como ficou dividido:** {nome do perfil} — {n} pessoas · {nome do perfil} — {n} pessoas
> (cada pessoa recebe sempre do mesmo perfil).
>
> Posso colocar essas pessoas na rotina? Ela continua **parada** — nada é curtido ainda.

- Se `empresas_bloqueadas` vier preenchido, liste as empresas com o número de pessoas de cada uma.
- ⛔ **obrigatório:** nunca ofereça "mandar mesmo assim" para bloqueio, opt-out ou já-respondeu.
- Se a rotina **já estiver no ar**, troque a última linha pelo bloco `ROTINA-NO-AR`.

## `ROTINA-NO-AR` — mexer numa rotina que já está funcionando

> ⚠️ Essa rotina **já está no ar**. As pessoas novas entram na fila e podem começar a receber reações **nos
> próximos minutos**, sem etapa de revisão. Confirma?

## `RESUMO-ATIVACAO` — o resumo de segurança antes do "sim" (RF-16)

> **Antes de colocar no ar — confere comigo:**
>
> | Item | Como vai ficar |
> |---|---|
> | Pessoas na rotina | **{alvos_ativos}** |
> | Perfis que vão reagir | {nome} ({reacoes_por_dia}/dia) · {nome} ({reacoes_por_dia}/dia) |
> | Reação | **{Curtir 👍}** |
> | Duração | **{duracao_dias} dias** — encerra sozinha em **{ends_at, dd/mm}** |
> | Horário | **{Nome do perfil}**: {dias}, das {hour_start}h às {hour_end}h no horário de **{cidade}** *(uma linha por perfil — o horário é de quem reage, não do público)* |
> | Por pessoa | no máximo **{max_por_lead}** publicações no total, **{max_por_lead_por_dia}** por dia |
> | Filtro de conteúdo | **{ligado — pulo o que for delicado / DESLIGADO}** |
> | Alcance realista | cerca de **{alvos_alcancaveis_estimado}** pessoas até o fim do prazo |
>
> ⚠️ **As reações são públicas e permanentes.** Depois de curtir, **não é possível descurtir por aqui** — o
> LinkedIn, pelo nosso provedor, não permite remover a reação por integração. Se precisar tirar alguma, vai
> ter de ser à mão, no LinkedIn, pelo mesmo perfil que curtiu (eu te dou a lista a qualquer momento).
>
> **Posso colocar no ar?**

- ⛔ **obrigatório:** o parágrafo de irreversibilidade, inteiro. Não resuma, não jogue para o rodapé.
- ⛔ **obrigatório:** o "Alcance realista". Se ele for menor que o número de pessoas, acrescente:
  *"para alcançar as {alvos_ativos}, precisaria de mais dias ou mais perfis — quer ajustar?"*
- Se o filtro estiver desligado, escreva **DESLIGADO** por extenso e diga que nada será conferido antes de
  curtir.
- ⛔ **obrigatório:** o horário sai de `li_market_config` pelo **mercado de cada perfil** (`§0` das receitas),
  nunca do mercado da rotina. Com perfis de mercados diferentes, uma linha para cada.
- Depois do "sim": *"Pronto — está no ar. Ela se encerra sozinha em {data}, e você pode pausar ou ver o
  status quando quiser."*

## `RECUSAS` — quando a ativação não pode acontecer

| Motivo | Mensagem |
|---|---|
| `sem_conta_disponivel` | "Nenhum dos perfis escolhidos está pronto para reagir agora ({motivo de cada um}). Quer escolher outro perfil?" |
| `sem_alvo` | "A rotina ainda não tem ninguém. Quer que eu carregue as pessoas agora?" · se `alvos_no_teto` > 0, a causa é outra: "Todas as pessoas dessa rotina já receberam o máximo de reações. Posso **subir o máximo por pessoa** ou criar outra rotina — qual prefere?" Carregar de novo **não** resolve esse caso |
| `duracao_vencida` | "O prazo dessa rotina já terminou — por isso ela não entra no ar como está. Posso **aumentar a duração**: quantos dias?" ⛔ **e só isso.** Depois de estender, volte ao `RESUMO-ATIVACAO` inteiro e peça o "sim" da ativação. O número de dias **não** é autorização para colocar no ar |

## `RELATORIO-STATUS` — os quatro blocos (RF-14)

> **Engajamento "{nome}" — {no ar / parada / encerrada}**
>
> **1. Andamento:** dia {duracao_dias - dias_restantes} de {duracao_dias} · encerra em {ends_at, dd/mm} · **{alvos_ativos} pessoas**
> na rotina ({alvos_exauridos} já receberam tudo, {alvos_sem_perfil} sem perfil válido).
> **2. Volume:** **{reacoes} reações** em **{leads_alcancados} pessoas** ({cobertura_pct}% da lista) ·
> {reacoes_hoje} hoje · {posts_reprovados_na_triagem} publicações puladas pelo filtro.
> **3. O que foi curtido, por pessoa** *(esta é também a lista para remoção manual)*:
>
> | Pessoa | Publicação | Quando | Perfil que curtiu |
> |---|---|---|---|
> | {nome} — {empresa} | {publicacoes[].post_url} | {dd/mm HH:MM} | {publicacoes[].conta_nome} |
>
> **4. Saúde:** {falhas_24h} falhas nas últimas 24h · {leads_sem_post} pessoas sem publicação nova ·
> limite do dia: **{Nome do perfil}** — {used_today} de {daily_react_cap} reações usadas *(uma linha por perfil)*.
>
> **Leitura:** {uma ou duas linhas de interpretação}.

- ⛔ **obrigatório:** o bloco 3 sai com **link, data e perfil que curtiu** — sem os três, ele não serve como
  lista de remoção manual. O perfil é o **`conta_nome` de dentro da publicação** (quem curtiu de fato);
  o do lead (`conta_atribuida_nome`) é o perfil de hoje e muda quando a rotina troca de contas.
- ⛔ **obrigatório:** o limite do dia sai **uma linha por perfil** de `saude.contas[]` (`display_name`,
  `used_today`, `daily_react_cap`), como o "Horário" do `RESUMO-ATIVACAO`. Com dois perfis, mostrar um só pode
  esconder justamente o que já está no teto.
- `detalhe_truncado = true` → acrescente: *"a lista está cortada; posso mostrar o restante"*.
- {leads_sem_reacao} pessoas ainda sem nenhuma reação: diga o número, **não** as misture no bloco 3.
- Sem dados ainda (rotina recém-criada): diga que **ainda não há dados**, não invente zero como resultado.

## `POR-QUE-PARADA` — quando o usuário pergunta por que nada acontece

Leia `saude.contas[]` e responda **a causa**, sem citar campo:

| No status | Mensagem |
|---|---|
| `janela_horaria_aberta = false` | "Está fora do horário de trabalho desse perfil ({cidade}) — volta a agir no próximo dia útil, às {hour_start}h." |
| `left_today = 0` | "Esse perfil já usou o limite de hoje ({daily_react_cap} reações). Recomeça amanhã." |
| `sender_active = false` | bloco `CONTA-INDISPONIVEL` |
| `sem_balde_de_leitura = true` | "Esse perfil ainda não está preparado para procurar publicações — quem cuida das contas precisa ligar isso. Enquanto não ligar, a rotina fica parada por ele." |
| tudo verde e sem reação | "Está tudo certo com os perfis; ninguém publicou nada novo desde a última passada." |

## `PARAR` — depois de parar (RF-10)

> Pronto: a rotina **{está pausada / foi encerrada}** e **não vai curtir mais nada**.
>
> ⚠️ **As {reacoes_no_ar} reações já feitas continuam no ar** (em {leads_com_reacao} pessoas). Parar
> **não remove nenhuma** — o LinkedIn, pelo nosso provedor, não permite remover reação por integração.
> Se quiser tirar alguma, eu te mostro a lista completa (publicação, data e o perfil que curtiu) para
> remoção manual.
> {se `disparos_possivelmente_em_voo` > 0:} Algumas poucas reações já estavam a caminho e ainda podem sair
> nos próximos minutos.
> {se pausada:} Quando quiser, é só pedir para religar.

- ⛔ **obrigatório:** as duas primeiras frases do parágrafo de aviso. Nunca escreva "cancelei", "revertido",
  "desfeito" nem "removi".
- Antes de parar, **pergunte qual gesto** — pausar (reversível) ou encerrar (definitivo) —, exceto se o
  usuário pediu parada de emergência.

## `PEDIDO-DESFAZER` — quando pedem para desfazer (ex-RF-11)

> **A remoção automática não está disponível.** O LinkedIn, pelo nosso provedor, não permite remover a
> reação por integração — então eu não consigo descurtir daqui. O que eu consigo é te dar **exatamente o
> que foi curtido**, para remover à mão:
>
> | Publicação | Quando | Perfil que curtiu |
> |---|---|---|
> | {publicacoes[].post_url} | {dd/mm HH:MM} | {publicacoes[].conta_nome} |
>
> **Como remover:** entre no LinkedIn **pelo perfil da última coluna** (só ele consegue), abra o link, e
> clique na reação embaixo da publicação para desfazê-la.
>
> Quer que eu **pause a rotina** também, para não haver reação nova enquanto você faz isso?

- ⛔ **obrigatório:** não é um "erro", não é uma recusa seca, e **não** vem com promessa de que um dia sai.
  Também **não** ofereça alternativa técnica ("posso tentar por outro caminho") — não existe.
- ⛔ **obrigatório (LGPD):** se o pedido vier junto de apagar a pessoa do cadastro, avise **antes**:
  *"a remoção no LinkedIn precisa ser feita **antes** de apagar o cadastro — depois disso o endereço das
  publicações se perde e a curtida continua pública."*

---

# Casos de borda

## `SEM-POST`
> {n} pessoas não tiveram publicação nova nessa passada — a rotina segue verificando enquanto estiver no ar.
> Não é erro: só significa que essas pessoas não publicaram nada ainda.

## `TETO-ATINGIDO`
> O perfil {nome} já usou as {daily_react_cap} reações do dia. O que ficou de fora **não se perde** — entra
> amanhã, no começo do horário de trabalho. É o limite que protege a conta.

## `CONTA-INDISPONIVEL`
> O perfil **{nome}** não está conectado ao LinkedIn agora, então ele não consegue reagir. Quem cuida das
> contas precisa reconectá-lo. Enquanto isso: quer usar outro perfil, ou seguir só com os que estão prontos?

## `AVISO-MERCADO`
> Uma coisa importante: o horário é o **do perfil que reage**, não o do público. Como {nome do perfil} é
> {do mercado dos EUA}, as reações saem no **horário comercial de {cidade}** ({hour_start}h–{hour_end}h),
> mesmo que as pessoas da lista sejam do Brasil. Pode ser assim, ou prefere um perfil de {mercado do público}?

## `FORA-DA-JANELA`
> Agora está fora do horário de trabalho ({dias úteis, {hour_start}h–{hour_end}h em {cidade}), então a rotina
> está quieta — isso é o esperado. Ela volta a agir no próximo dia útil.

## `SEM-PESSOA-VALIDA`
> Nenhuma pessoa da lista pôde entrar: {motivo predominante, em português — empresa bloqueada, pediram para
> não receber, já responderam, sem LinkedIn, ou repetidas}.

Feche com a saída que corresponde ao motivo, e **só** a ela:
- **sem LinkedIn** → "para engajamento cada pessoa precisa do endereço do LinkedIn — quer que eu te mostre o
  formato da planilha de novo?"
- **bloqueio / pediram para parar / já responderam** → não há o que corrigir: essas pessoas ficam de fora por
  regra. Ofereça **outra lista ou outra campanha**. ⛔ Nunca mande arrumar uma planilha que está certa, e
  nunca sugira contornar a exclusão.
