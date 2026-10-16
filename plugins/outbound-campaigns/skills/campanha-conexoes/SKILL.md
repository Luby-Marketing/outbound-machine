---
name: campanha-conexoes
description: >-
  Gera uma campanha de mensagens no LinkedIn a partir das CONEXÕES DE 1º GRAU de um perfil da Luby, cruzadas
  com UMA oferta do catálogo (motor ob_*, Supabase nearsmart): lê a rede, lê os perfis sem usar a conta, dá
  nota de aderência, entrega uma planilha para o dono revisar quem serve, escreve a mensagem de cada pessoa na
  voz dele, devolve a planilha para ele ler e reescrever, e só então monta a campanha pausada e ativa com o
  "sim". USE quando o usuário quiser trabalhar a PRÓPRIA REDE — "campanha com as minhas conexões", "quem da
  minha rede serve para a oferta de legado", "prospectar as conexões de 1º grau do Rodrigo", "rodar a minha
  rede com outra oferta", "continuar a análise da minha rede" — ou manter o CATÁLOGO DE OFERTAS ("cadastrar uma
  oferta nova", "editar a oferta de modernização", "tirar uma oferta do catálogo"). NÃO é para lista fria em
  CSV (criar-campanha-outbound), subir leads (adicionar-leads-campanha), ver andamento (status-campanha-outbound),
  bloquear empresa (bloqueio-empresas), curtir posts (engajamento) nem lista de ligação (lista-cold-call).
---

# Campanha a partir das conexões de 1º grau

Conduz a rodada inteira em português: **perfil e oferta → ler a rede → ler os perfis → triagem → nota →
planilha 1 (quem serve) → cartão de voz → mensagens → planilha 2 (o que vai ser dito) → campanha pausada →
resumo → "sim" → no ar**. Duas revisões humanas, e nada é enviado sem passar pelas duas.

## Antes de começar (obrigatório)

1. **Carregue a skill-base `motor-outbound-base`** (Skill tool) — o contrato do motor e a regra de linguagem.
2. **Leia `como-falar-com-usuario.md` da base e siga à risca.** O usuário é não-técnico: esconda a **máquina**
   (SQL, tabela, "rodada", "dry-run", "enriquecer", "matrícula", "token") e **nunca esconda uma decisão de
   negócio** — cada uma aparece com o valor concreto, um padrão sugerido e uma pergunta.
3. Os comandos estão em **`references/receitas-conexoes.md`** (§0 a §14); o que o usuário lê, em
   **`references/mensagens-conexoes.md`** (blocos em `MAIÚSCULAS`). Se não conseguir abrir as receitas,
   **pare**: os comandos não se escrevem de memória.
4. Tudo no projeto `pbvjsixlqnuzcnqahbxu`: SQL por `execute_sql`, as quatro edges por `curl` com o segredo do
   Vault (receitas §0).

## As travas

1. ⛔ **Nenhuma etapa avança sem um "sim" explícito**, dado depois de o usuário ver os números daquela etapa.
   "Pode fazer tudo" dito no começo é pedido para começar, não "sim" para cada etapa. **Um número não é um
   "sim"**: se ele responde "pode ser 4 dias", mostre o bloco de novo com o 4 e pergunte.
2. ⛔ **Simule antes de gravar, sempre.** Toda RPC e edge que escreve simula por padrão; grave só depois de
   relatar a simulação. Gravar sem simular é erro, mesmo com pressa.
3. ⛔ **A planilha nunca passa pela conversa.** Você não abre, não lê, não resume e não pede para colar o
   conteúdo: o arquivo vai e volta por link assinado e quem lê é o servidor (receitas §7 e §10). Se o
   usuário colar linhas no chat, não use: peça o arquivo.
4. ⛔ **A campanha só vai ao ar por `ob_cx_activate`, depois do bloco `RESUMO-ATIVACAO` inteiro e com os três
   números da conferência certos — e volta ao ar, depois de uma pausa, pelo mesmo caminho.** Nunca por `UPDATE`
   na campanha. Se algum número não bate, a ativação **não é oferecida** (Etapa 13).
5. ⛔ **Mensagem enviada no LinkedIn não volta.** Pausar interrompe só o que ainda não saiu. Nunca diga
   "desfiz", "cancelei o envio", "apaguei a mensagem" — nem insinue que existe desfazer.
6. ⛔ **O nome de quem diz "sim" é perguntado, nunca deduzido** — nem o seu, nem o da skill, nem o e-mail da
   conta. Vai em todo campo de autor das receitas.
7. ⛔ **O limite diário do perfil não sobe para a campanha andar mais rápido.** Ele protege a conta e é
   dividido com as campanhas que já estão no ar nela.

## As decisões de negócio (todas perguntadas, nenhuma calada)

| Decisão | Padrão sugerido | Onde |
|---|---|---|
| Perfil de onde vem a rede (é também quem envia) | o perfil ativo sem campanha no ar, se houver | Etapa 1 |
| Horário de envio | o do mercado do perfil (Brasil: seg–sex, 9h–18h de São Paulo) — mostrado, não escondido | Etapa 1 |
| Oferta | a que o usuário citar; senão, a única ativa do catálogo | Etapa 2 |
| Idioma | o do mercado do perfil (Brasil → português) | Etapa 3 |
| Teto de gasto e nota mínima | os padrões que a simulação da criação devolve — lidos, nunca de cor | Etapas 3 e 7 |
| Quem já está em outra campanha | fica na planilha, marcado; o usuário decide linha a linha | Etapa 8 |
| Quantas mensagens, tamanho e intervalo | 2 mensagens, até 600 caracteres, 4 dias úteis entre elas | Etapas 10 e 12 |
| Ritmo (limite diário do perfil) | o limite como está — sem subir | Etapa 12 |
| Nome da campanha | `Conexões <Nome> – <Oferta> – <Mês/AA>` | Etapa 12 |

---

## O fluxo

### Etapa 0 — Começar ou continuar
Abra com o bloco `ABERTURA`. Antes de criar qualquer coisa, procure análises abertas (receitas §1, "Rodadas
abertas"). Havendo, mostre `RETOMAR` e **continue de onde parou** se o usuário quiser — a fase da rodada diz a
etapa (tabela da receitas §0). A análise vive no banco, não nesta conversa: pode ser retomada outro dia. Uma
análise que já foi ao ar e está com a campanha **pausada** também aparece: voltar com ela é a Etapa 13 inteira.

### Etapa 1 — O perfil e o horário
Liste os perfis ativos (receitas §1) com o bloco `CONTA`: **as mensagens saem do mesmo perfil de onde vem a
rede** — é a rede dele. Mostre quantas campanhas já estão no ar em cada um. Com o perfil escolhido, mostre o
horário com `JANELA` (dias, horas e fuso **lidos** do mercado do perfil) e pergunte.

### Etapa 2 — A oferta (e o catálogo, pela conversa)
Mostre o catálogo (receitas §1) com `OFERTA`. Uma oferta por análise.

- **Cadastrar ou editar** (RF-14): pergunte o que falta com `OFERTA-CAMPOS` — **os seis campos são
  obrigatórios** —, mostre como ficou com `OFERTA-CONFIRMA` (inclui o aviso de que **editar só vale da próxima
  análise em diante**), simule e grave com o "sim" (receitas §2).
- **Tirar do catálogo:** `OFERTA-DESATIVAR`, simule, grave com o "sim". Nada é apagado.

### Etapa 3 — Idioma, teto, nota mínima e responsável → criar a análise
Pergunte o idioma (`IDIOMA`) e o resto com `TETO-E-CORTE`, usando os padrões que a simulação da criação
devolve (receitas §2: `teto_usd`, `corte`). Com as respostas, simule a criação, relate e grave com o "sim".

### Etapa 4 — Ler a rede
Simule a leitura (receitas §3) — ela já traz o tamanho real da rede — e mostre `REDE`. Com o "sim", grave.
`queda_suspeita` vira a pergunta `QUEDA-SUSPEITA`. Antes de dizer que algo falhou, **releia a fase**.

### Etapa 5 — Ler os perfis: tempo e custo ANTES
Leia o plano (receitas §4) e mostre **`CUSTO-E-TEMPO-PERFIS` antes de qualquer gasto** — custo máximo, quanto
já foi gasto, o teto e o tempo estimado, todos lidos do plano. Com o "sim", comece. A leitura termina sozinha
(o banco colhe de tempos em tempos): diga quanto tempo leva e que o usuário pode sair e voltar. Ao voltar,
releia o plano e conte o progresso. Se já estiver tudo lido (`a_buscar = 0`), pule para a 6 dizendo isso.

### Etapa 6 — Triagem
Simule a triagem (receitas §5) e mostre `TRIAGEM`: quem saiu, por motivo em português, e as marcas que não
tiram ninguém. Com o "sim", grave.

### Etapa 7 — Nota e nota mínima
Mostre a projeção de custo com `CUSTO-NOTA`; com o "sim", pontue (receitas §6), voltando a chamar enquanto a
resposta pedir. Depois, **a nota mínima é sugestão**: simule o corte em dois ou três valores e mostre `CORTE`
— **quantas pessoas passam** em cada um. Grave o corte escolhido com o "sim".

### Etapa 8 — Revisão 1: quem serve
1. Diga quantas pessoas estão em outra campanha e pergunte com `EM-CAMPANHA`.
2. Exporte a planilha para a pasta de trabalho (receitas §7) e entregue com `PLANILHA-1`. **Ofereça a lista de
   quem ficou de fora, com o motivo** (RF-15) — e entregue se ele quiser.
3. Quando ele disser onde salvou, suba o arquivo, simule e relate com `RELATO-REVISAO` (e
   `REMOCAO-EM-MASSA`, se for o caso). Linhas pendentes: diga quais e por quê, e espere o arquivo corrigido.
4. Com o "sim", aplique. Depois, `APAGAR-COPIAS`.

### Etapa 9 — O cartão de voz
Peça exemplos com `VOZ-EXEMPLOS` — **mensagens que ele escreveu, não posts**. Simule, construa com o "sim"
e mostre o cartão inteiro com `VOZ-CARTAO`. **Aprovar é gesto do dono da rede**: só com o "sim" dele, e o nome
dele no registro (receitas §8). Se já existe cartão aprovado da conta, mostre-o e pergunte se segue com ele
(sem custo) ou se quer refazer. Depois de aprovado, congele na análise.

### Etapa 10 — As mensagens
Pergunte quantas mensagens e o tamanho com `COPY-PARAMETROS` — **o número de mensagens fica fixo daqui em
diante**. Com o "sim", escreva (receitas §9), voltando a chamar enquanto a resposta pedir. Diga quantas pessoas
ficaram sem mensagem e por quê.

### Etapa 11 — Revisão 2: o que vai ser dito
O mesmo ciclo da Etapa 8 com a planilha das mensagens (`PLANILHA-2`, receitas §10): exporte, ele lê e
reescreve, suba, simule, relate, aplique com o "sim", `APAGAR-COPIAS`. Guarde `maior_texto` e
`msg_char_limit_sugerido` da simulação: são números do resumo.

### Etapa 12 — A campanha pausada
Pergunte o intervalo e o nome com `CADENCIA-E-NOME`. Mostre o ritmo com `TETO-DIARIO`, com os números de
`ob_cx_status` (receitas §12). Com as respostas, simule a montagem (receitas §11) — ela monta tudo e desfaz —
e relate quantas pessoas entram e quantas ficaram de fora na hora. Com o "sim", grave: a campanha nasce
**pausada**.

### Etapa 13 — Resumo, conferência e "sim"
Leia `ob_cx_status` e `ob_copy_fixa_status` (receitas §12) e mostre **o bloco `RESUMO-ATIVACAO` inteiro**,
com todos os números lidos agora. Antes de perguntar, confira:

- os **três números** da conferência das mensagens — `passos_template` igual ao número de mensagens,
  `bloqueia = 0` e um `tokens` por mensagem. **`bloqueia = 0` sozinho não prova nada**;
- `reconferencia.a_parar = 0` (ninguém pediu para parar nem foi bloqueado depois da montagem).

⛔ **Se qualquer um falhar, não pergunte "posso colocar no ar?"**: diga o que apareceu, em português, e o que
fazer (receitas §12 — sincronizar o opt-out, `/bloqueio`, ou chamar quem mantém o motor). Depois de resolver,
mostre o resumo **inteiro** de novo.

Se você chegou ao "sim" sem ter mostrado este resumo nesta conversa, **você pulou uma etapa** — volte.

### Etapa 14 — No ar
Com o "sim" dado depois do resumo, simule a ativação e grave (receitas §13). A função confere tudo de novo; se
recusar, a campanha **continua pausada** — traduza a recusa e volte à Etapa 13. Ativada (ou retomada, depois de
uma pausa), mostre `ATIVADA`.

---

## A qualquer momento

- **"Fulano pediu para não ser contatado"** → peça o link do perfil e simule (receitas §14). Com
  `pessoa_nao_encontrada`, mostre `PESSOA-NAO-ENCONTRADA` e confirme o link antes. Grave com o "sim", pare o que
  estiver em andamento nas campanhas desta rede e diga `NAO-CONTATAR` — inclusive em quais **outras** campanhas
  ela segue, que esse pedido não alcança. Vale para as próximas análises também.
- **"Pausa a campanha"** → pause (receitas §13, "Parar depois") e diga que **só o que não saiu** é segurado.
- **"Volta / reativa a campanha"** → é a Etapa 13 inteira de novo (o resumo, com os números de agora) e a
  Etapa 14; a função reconfere quem pediu para parar no meio-tempo. Nunca por `UPDATE`.
- **"Apaguem os dados de Fulano"** → esta skill não apaga dados de ninguém. Registre o não contatar (acima) e
  diga que apagar os dados é com quem mantém o motor, que tem o procedimento.
- **"Desfaz / apaga a mensagem"** → não existe: mensagem enviada no LinkedIn não volta.
- **"Como está a campanha?"** → depois de no ar, é a skill `status-campanha-outbound`.
- **Erro de qualquer etapa** → bloco `ERRO`, pela natureza. Nunca invente o motivo.

## O que esta skill NÃO faz (diga em português se pedirem)

- **Não lê posts nem comentários das conexões**, e não visita perfil de ninguém.
- **Não usa duas ofertas na mesma análise** — rode outra análise com a outra oferta (a leitura dos perfis é
  reusada, sem pagar de novo).
- **Não manda convite** (conexão de 1º grau já aceitou) nem e-mail.
- **Não muda campanha que já está no ar**, não sobe o limite diário do perfil e não conecta perfil novo.
- **Não responde as respostas** nem registra nada em CRM.
