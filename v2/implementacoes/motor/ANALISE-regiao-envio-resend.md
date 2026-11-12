# Região de envio do Resend: o tamanho do problema e as saídas

Medido em 06/11/2026, olhando os últimos 90 dias. Só leitura: nada foi mudado no banco, no Resend nem nas campanhas.
A decisão é da Karime.

## Resumo

- **Seis dos sete domínios de envio saem por São Paulo** (região `sa-east-1` do Resend): `lubysoftware.com`,
  `.com.br`, `.co`, `.tech`, `luby.co` e `luby.com.br`. Só o `nearsmarter.com` sai pelos EUA (`us-east-1`).
- Alguns domínios americanos não respondem a quem consulta de fora dos EUA. Para esses, **nada do que sai por São
  Paulo chega**. O e-mail volta 14 horas depois com "domínio não encontrado", e o mesmo e-mail pelos EUA chega.
- Em 90 dias, isso aconteceu com **23 empresas**, gerou **253 bounces** e deixou **56 pessoas** sem receber nada.
  Entre elas estão a HMA, o condado de Santa Barbara, a Southern California Edison, a Bread Financial, a Essent e a
  Jefferson.
- Sem esse efeito, a taxa de bounce da conta cairia de **2,02% para 1,75%**. Ele explica 1 em cada 6 bounces que
  saem por São Paulo.
- **O problema cresceu.** Em setembro, cerca de 40% do envio para os EUA saía pelos EUA. Em novembro, quase 100% sai
  por São Paulo.
- **Recomendação: recriar os domínios `lubysoftware.*` na região dos EUA**, um de cada vez, num sábado, começando
  pelo `lubysoftware.tech`. As outras duas saídas resolvem menos e custam mais (seção 3).

## 1. O que acontece

Para entregar um e-mail, o servidor do Resend pergunta ao DNS do destinatário: "para onde mando o e-mail de
`hma.com`?". Algumas empresas e órgãos americanos configuram o DNS para responder só a perguntas que vêm dos EUA.

- **Saindo dos EUA** (`nearsmarter.com`), a pergunta é respondida e o e-mail chega.
- **Saindo de São Paulo** (`lubysoftware.*`), ninguém responde. O Resend tenta por 14 horas e desiste com
  `Message expired … Unable to lookup DNS` ("não consegui achar o domínio").

Conferi isso de dois lugares. Do Brasil, `hma.com`, `countyofsb.org`, `essent.us`, `jefferson.edu`, `mt.gov`,
`reyrey.com`, `silverstatecu.com` e `conwayregional.org` dão "servidores não responderam". Consultados de um servidor
nos EUA, os oito respondem na hora, com servidor de e-mail ativo (Proofpoint, Mimecast, Microsoft).

Esse bounce é do tipo "temporário". Ele não marca a pessoa como inválida e não encerra a cadência, então **cada
toque da cadência volta de novo**: o `hma.com` recebeu 94 envios por São Paulo, de 25 pessoas, e todos voltaram.

## 2. O tamanho do problema (90 dias)

### 2.1 Envios e bounces por região, na conta inteira

| Região | Envios | Entregues | Bounces | Taxa de bounce | Bounce "domínio não encontrado" |
|---|---|---|---|---|---|
| São Paulo (`lubysoftware.*`, `luby.*`) | 73.422 | 72.357 | 1.521 | 2,07% | 490 (0,67%) |
| EUA (`nearsmarter.com`) | 19.601 | 19.332 | 355 | 1,81% | 47 (0,24%) |
| **Conta** | **93.023** | **91.689** | **1.876** | **2,02%** | **537** |

Inclui o aquecimento e todo envio pelo Resend. O "domínio não encontrado" é quase 3 vezes mais frequente por São Paulo.

### 2.2 Os 82 domínios que voltaram como "domínio não encontrado" por São Paulo

Separei cada domínio pela prova disponível: se os EUA já entregaram para ele e o que o DNS responde de cada lugar.

| Grupo | Domínios | Bounces por SP | Como sei |
|---|---|---|---|
| **Problema de região, provado pela entrega**: os EUA entregaram, SP nunca | 4 | 143 | `hma.com` 36 de 36 pelos EUA × 0 de 94 por SP; `countyofsb.org` 24/24 × 0/46; `apexcrypto.com` 6/6 × 0/3; `conwayregional.org` 6/6 × 0/1 |
| **Problema de região, provado pelo DNS**: não responde do Brasil e responde dos EUA | 5 | 44 | `essent.us`, `jefferson.edu`, `reyrey.com`, `silverstatecu.com`, `mt.gov` (este falha às vezes: SP entregou 64 de 69) |
| **Problema de região, provável**: o domínio tem servidor de e-mail ativo para qualquer um, SP nunca entregou e os EUA nunca tentaram | 11 | 62 | `sce.com` (0 de 21), `txcus.com`, `pepsibottlingventures.com`, `breadfinancial.com`, `adsenv.com`, `fosaudit.com`, `lynred-usa.com`, `greatamericaninsurancegroup.com`, `lvhn.org` (o e-mail dele passa pela Jefferson), `voidandkey.com`, `gaijin.ru` |
| **Problema de região, intermitente**: SP entrega quase sempre | 3 | 4 | `flushingbank.com`, `elctechdev.com`, `tcrest.com` |
| **Subtotal: região** | **23** | **253** | |
| Domínio morto de verdade (não existe, sem servidor de e-mail, ou recusa de qualquer lugar) | 57 | 226 | 11 não existem, 6 recusam e-mail de propósito, 4 com DNS quebrado, 36 só têm site. A resposta é a mesma do Brasil e dos EUA |
| Incerto: não responde de nenhum dos dois lados | 2 | 10 | `bpa.gov`, `conceptcompany.com` (os EUA entregaram 6 de 6 em setembro) |
| Sem remetente identificado | — | 1 | |
| **Total** | **82** | **490** | |

O grupo "provável" é o menos certo. Para fechar a dúvida, falta um envio pelos EUA para esses domínios ou uma consulta
de DNS feita de dentro da própria região de SP.

### 2.3 Por campanha dos EUA

Só as campanhas atingidas. "Taxa sem região" é a taxa de bounce que a campanha teria se esses 253 envios tivessem
chegado.

| Campanha | Situação | Envios | % por SP | Bounces | Deles, por região | Taxa | Taxa sem região |
|---|---|---|---|---|---|---|---|
| Teste Wagner Signals | ativa | 35.808 | 66% | 856 | 109 | 2,39% | 2,09% |
| AI Legacy Modernization - Sem Porte - US - Out/26 | ativa | 11.916 | 94% | 321 | 78 | 2,69% | 2,04% |
| AI Legacy Modernization - US - Ago/26 - Lote 1 | ativa | 3.373 | 100% | 75 | 21 | 2,22% | 1,60% |
| AI Legacy Modernization - ICP A Legacy-Bound | ativa | 3.072 | 100% | 94 | 17 | 3,06% | 2,51% |
| AI Legacy Modernization - ICP B Scale-ups | ativa | 3.781 | 100% | 225 | 9 | 5,95% | 5,71% |
| AI Implementation - Manufacturing - US - Set/26 | concluída | 2.761 | 100% | 35 | 6 | 1,27% | 1,05% |
| CTOs em Transição — US — Indicação | ativa | 2.698 | 100% | 43 | 4 | 1,59% | 1,45% |
| AI Legacy Modernization - ICP C Indústria e Energia | ativa | 1.189 | 100% | 19 | 3 | 1,60% | 1,35% |
| LoansOps B - Fragmented Loan Ops | ativa | 746 | 100% | 22 | 3 | 2,95% | 2,55% |
| Money20/20 US - Meetings - Out/26 | ativa | 428 | 100% | 5 | 3 | 1,17% | 0,47% |

As outras 16 campanhas dos EUA não tiveram bounce por região. Somadas, as campanhas dos EUA mandaram 71.470 e-mails:
57.329 por São Paulo (80%) e 14.141 pelos EUA.

A ICP B (5,95%) tem outro problema, de lista: só 9 dos 225 bounces são de região.

### 2.4 Pessoas

- **56 pessoas** desses 23 domínios voltaram em todos os toques nos 90 dias. Nenhuma foi marcada como inválida nem
  suprimida, porque o bounce é "temporário".
- **15 pessoas** desses domínios estão hoje em campanha ativa, com cadência em andamento, todas com caixa de São
  Paulo: 5 do `mt.gov`, 4 do `hma.com`, 2 do `flushingbank.com` e 1 de cada um destes: `countyofsb.org`,
  `conwayregional.org`, `essent.us`, `elctechdev.com`. Os próximos toques delas devem voltar do mesmo jeito.
- Para frente: nas campanhas dos EUA ativas há 3.387 matrículas em andamento com caixa de São Paulo, e 795 delas são
  de domínios que nunca receberam e-mail nosso. Pela taxa observada (23 de 8.444 domínios atingidos por SP, 0,27%),
  devem aparecer **2 ou 3 domínios novos** com o problema nessas 795. Em geral são empresas grandes, com muitas
  pessoas na lista, como a HMA.

### 2.5 Quanto pesa na taxa de bounce

| | Hoje | Sem o efeito da região |
|---|---|---|
| Conta inteira | 2,02% (1.876 de 93.023) | **1,75%** (1.623) |
| Só São Paulo | 2,07% (1.521 de 73.422) | 1,73% (1.268) |

O efeito da região é **0,27 ponto** na taxa da conta. É real, mas não é o maior. Dos 1.521 bounces de São Paulo:

- 457 (30%) são caixa que não existe;
- 387 (25%) são bloqueio do destinatário;
- 253 (17%) são região;
- 226 (15%) são domínio morto;
- 198 (13%) são outros motivos.

A maior parte vem da qualidade da lista, não da região.

### 2.6 Por que piorou agora

Envio para os EUA por semana:

| Semana | Pelos EUA (`nearsmarter`) | Por São Paulo |
|---|---|---|
| 31/08 | 3.303 | 7.412 |
| 07/09 | 3.048 | 5.336 |
| 21/09 | 1.710 | 2.581 |
| 05/10 | 1.032 | 5.326 |
| 19/10 | 244 | 6.540 |
| 02/11 | 3 | 4.517 |

Em setembro, a "Teste Wagner Signals" usava caixas `nearsmarter.com`, e elas cobriam parte dos domínios que São
Paulo não alcança. Desde outubro:

- essas caixas estão desligadas nela;
- a "Wagner Signals - Nearsmarter" foi pausada pela trava de bounce em 06/10.

Por isso a última entrega pelos EUA para `hma.com` e `countyofsb.org` foi em 29 e 30/09. Desde então, todo envio
para eles volta. O último bounce do `hma.com` foi hoje.

## 3. As saídas

### Saída 1: recriar os domínios `lubysoftware.*` na região dos EUA

**Como é:** o Resend não muda a região de um domínio que já existe ([Choosing a Region](https://resend.com/docs/dashboard/domains/regions)).
Para cada domínio, o caminho é:

1. apagar o domínio no Resend;
2. criar de novo com o mesmo nome, escolhendo `us-east-1`;
3. trocar no DNS os registros que ele pedir (a assinatura DKIM nova e os registros de envio e de recebimento, que
   mudam de região);
4. esperar a verificação.

As caixas e os endereços continuam iguais: `wagner@lubysoftware.com` segue `wagner@lubysoftware.com`. Um texto mais
antigo do Resend diz que o suporte faz a migração ([Multi-Region](https://resend.com/blog/multi-region)). Vale
perguntar antes, porque isso evitaria apagar o domínio.

**Custo:** cerca de 1 hora por domínio para quem cuida do DNS, mais o tempo de propagação. Feito com calma, um
domínio por semana, são 4 a 6 semanas para os seis. O plano do Resend é o mesmo (a confirmar com eles).

**Riscos e como reduzir:**

- *Envio parado durante a troca.* Entre apagar e verificar, o domínio não envia. Os envios só rodam de segunda a
  sexta, então a troca no **sábado** não perde nenhum envio. As caixas do domínio ficam pausadas até a verificação, e
  o motor já sabe segurar a cadência enquanto a caixa está pausada.
- *Respostas perdidas durante a troca.* As caixas `lubysoftware.*` recebem as respostas pelo próprio Resend e
  encaminham. Enquanto o registro de recebimento não aponta para a região nova, uma resposta pode se perder. No sábado
  o volume de respostas é baixo, e a janela é de minutos a poucas horas.
- *Reputação.* A reputação no Gmail e na Microsoft acompanha principalmente o nome do domínio e a assinatura, e o nome
  não muda. O que muda são os servidores de saída: passam a ser os mesmos dos EUA que o `nearsmarter.com` já usa, com
  1,81% de bounce e entrega normal. Mesmo assim, vale começar por um domínio, medir uma semana e só depois seguir.
- *DNS errado.* Se um registro ficar errado, o domínio não verifica e as caixas ficam paradas. Mitigação: conferir no
  Resend antes de despausar.

**Resolve:** o problema inteiro, inclusive para os domínios que ainda não conhecemos e para as cadências em andamento,
porque a caixa de cada pessoa continua a mesma.

**E as campanhas para o Brasil?** Saindo dos EUA, um e-mail chega normalmente a destinatários brasileiros. Se quiser
cautela, dá para deixar `lubysoftware.com.br` e `luby.com.br` em São Paulo e usar só esses dois nas campanhas BR.

### Saída 2: passar as campanhas dos EUA para as caixas `nearsmarter.com`

**Como é:** usar só caixas `nearsmarter.com` nas campanhas dos EUA.

**Custo:** nenhum trabalho técnico.

**Limites e riscos:**

- *Não vale para quem já está na cadência.* A caixa de cada pessoa é escolhida quando ela entra na campanha e não
  muda depois. As 3.387 matrículas em andamento continuam por São Paulo, inclusive as 15 dos domínios afetados. Só
  as próximas cargas sairiam pelos EUA.
- *Capacidade.* São 7 caixas `nearsmarter.com` ativas, de 60 por dia cada (420/dia), mais 5 pausadas (300/dia). O
  envio para os EUA está em cerca de **1.060 por dia útil**. Mesmo religando as pausadas, cobre no máximo dois terços.
  Caixas novas exigem aquecimento de semanas.
- *Tudo num domínio só.* Todo o risco de reputação dos EUA ficaria no `nearsmarter.com`, que já teve uma campanha
  pausada pela trava de bounce (Wagner Signals - Nearsmarter, 5,97%).
- *Marca.* O remetente passa a ser Nearsmarter, não Luby.

**Resolve:** a região para as campanhas novas, até o limite de volume.

### Saída 3: escolher a caixa pelo destino

**Como é:** manter uma lista de "domínios que só respondem aos EUA" e mandar para eles por uma caixa
`nearsmarter.com`, e o resto por São Paulo. A lista seria alimentada pelo bounce "domínio não encontrado" de SP,
confirmado por uma consulta de DNS feita dos EUA.

**Custo:** mudança no motor, que hoje fixa a caixa na entrada da campanha. Seria preciso trocar a caixa no meio da
cadência para esses domínios, além de uma tabela nova e uma consulta de DNS automática. São dias de trabalho, mais
testes, numa parte do motor que roda ao vivo para todas as campanhas.

**Limites e riscos:**

- O primeiro e-mail para um domínio novo ainda volta, porque só depois dele o domínio entra na lista. Testar antes de
  cada carga exigiria consultar o DNS "como São Paulo", e isso não dá para fazer de dentro do Supabase.
- Mexe na função mais sensível do motor para resolver 0,27% dos envios.
- A pessoa recebe toques de duas caixas diferentes, o que quebra o fio da conversa.

**Resolve:** os domínios já conhecidos, com atraso de um bounce.

### Comparação

| | Saída 1: recriar nos EUA | Saída 2: só `nearsmarter` | Saída 3: rota por destino |
|---|---|---|---|
| Resolve as cadências em andamento | sim | não | sim, depois do 1º bounce |
| Resolve domínios ainda desconhecidos | sim | só nas cargas novas | não, um bounce antes |
| Volume | o de hoje | até ~720/dia | o de hoje |
| Trabalho | DNS de 6 domínios, gradual | nenhum | mudança no motor ao vivo |
| Risco principal | parada curta e reputação de IP nova | concentração e marca | regressão no motor |

## 4. Recomendação

**Saída 1, devagar:**

1. Perguntar ao suporte do Resend se eles migram a região sem apagar o domínio.
2. Começar pelo `lubysoftware.tech`: 4 caixas ativas, 240 por dia, o menor volume. Fazer a troca num sábado, com as
   caixas pausadas até verificar.
3. Medir uma semana: entrega, bounce e respostas chegando. Para provar que funcionou, os destinatários de prova são
   os domínios do grupo "provado" da seção 2.2.
4. Se estiver tudo bem, seguir com `lubysoftware.com`, `.co`, `luby.co` e, se quiser, os `.com.br`, um por semana.

Enquanto isso:

- A regra por região na rotina de higiene (achado A1 da tarefa 4.0) continua necessária. Sem ela, a rotina suprime
  domínio vivo no primeiro bounce de São Paulo. Depois da troca, a regra perde efeito sozinha, porque não haverá mais
  envio por São Paulo para os EUA.
- As 15 pessoas dos domínios afetados vão continuar voltando até a troca. Dá para tirá-las da cadência ou deixá-las
  esperar a troca do domínio da caixa delas. A decisão é sua.

A saída 2 só faz sentido como paliativo para uma campanha nova e pequena que não possa esperar. A saída 3 não compensa.

## 5. O que você precisa decidir

1. Qual saída seguir (recomendo a 1).
2. Se for a 1: quem mexe no DNS dos domínios `lubysoftware.*`, e em qual sábado começar.
3. O que fazer com as 15 pessoas em cadência nos domínios afetados.

Nada disso foi aplicado.

---

## Apêndice: como medi

| O quê | Fonte | Observação |
|---|---|---|
| Região de cada domínio | `mcp__resend__list-domains` | 6 em `sa-east-1`, `nearsmarter.com` em `us-east-1` |
| Envios e bounces por região | `email_events` (`email.sent`, `email.delivered`, `email.bounced`, 90 d), domínio do `email_from` → região | categoria do bounce por `ob_bounce_categoria` |
| Classes dos 82 domínios | `email_events` de toda a história, por domínio de destino e região de saída | "provado pela entrega" = os EUA entregaram e nunca falharam, e SP nunca entregou |
| DNS de cada lado | Do Brasil: `dns.google/resolve` (MX). Dos EUA: o mesmo endereço, buscado por um serviço de leitura de páginas que roda nos EUA | "não responde" do Brasil e resposta normal dos EUA = restrição por região. NXDOMAIN, "sem MX" e "MX nulo" foram iguais dos dois lados |
| Bounces por campanha | `ob_email_higiene_eventos` ⋈ `email_outbox.resend_email_id` ⋈ `ob_enrollments` ⋈ `ob_campaigns` | "dos EUA" = campanha com fuso `America/New_York` |
| Pessoas em campanha ativa | `ob_enrollments` em campanha `active`, fora de `completed/bounced/replied/…`, por domínio do e-mail | contagem só; nenhum nome ou e-mail no arquivo |
| Capacidade `nearsmarter` | `email_senders` e `ob_campaign_senders` | 7 caixas ativas de saída + 5 pausadas, 60/dia cada |

Limites:

- O grupo "provável" (11 domínios, 62 bounces) não tem prova dos EUA.
- A "taxa sem região" supõe que os 253 envios teriam chegado. Para o grupo provado, eles chegariam: os EUA entregaram
  100%.
- O bounce "temporário" também atrasa: alguns domínios intermitentes (`mt.gov`) entregam depois de um tempo, e isso
  não aparece como bounce.
