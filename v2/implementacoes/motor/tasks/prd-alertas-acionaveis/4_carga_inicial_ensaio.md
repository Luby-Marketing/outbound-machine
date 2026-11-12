# Carga inicial da higiene: ensaio para revisão, refeito com a região de envio (06/11/2026)

> ✅ **Decisão da Karime (06/11): "Sim, opção A".** Aplicada em 06/11 às 16:22:57 UTC (tarefa 4.5): os 21 da Lista 3
> como "revisado à mão", depois a carga com os 11 da Lista 1 e exatamente os 48 da Lista 2 (59 domínios inteiros), 60
> endereços (51 dos revisados + 9 das exceções por entrega recente) e 13 matrículas vivas afetadas, todas na Sem Porte.
> A exceção "entrega recente" ficou como estava (endereço suprimido no 1º bounce). O texto abaixo é o relatório como
> foi aprovado.
>
> Tarefa 4.4 de `prd-alertas-acionaveis`. **Nada foi aplicado.** É o resultado do ensaio, sem gravar nada, da carga
> dos domínios mortos dos últimos 90 dias (de 08/08 14:08 a 06/11 14:07 UTC). A carga só roda com o seu "sim".
>
> Esta versão substitui a das 13:30. A review da 4.0 mostrou que boa parte dos "domínios mortos" não estava morta:
> eles só não recebem o que sai pelo servidor do Resend em São Paulo. Os números e a recomendação mudaram.

## O que mudou desde a versão anterior

Suas caixas de e-mail saem por dois servidores do Resend:

| Caixas | Servidor do Resend |
|---|---|
| `lubysoftware.com`, `.com.br`, `.co`, `.tech`, `luby.co` e `luby.com.br` | **São Paulo** |
| `nearsmarter.com` | **Estados Unidos** |

Vários domínios americanos não respondem a consultas vindas do Brasil. Para eles, o e-mail que sai por São Paulo
volta 14 horas depois com "domínio não encontrado", e o mesmo e-mail pelos EUA chega normalmente. Exemplos:

| Domínio | Pelos EUA | Por São Paulo |
|---|---|---|
| `hma.com` | 36 de 36 entregues | 0 de 94 entregues |
| `countyofsb.org` (condado de Santa Barbara) | 24 de 24 entregues | 0 de 46 entregues |

A regra da limpeza agora leva isso em conta:

- **Domínio inteiro só sai da lista quando o envio pelos EUA também falhou.**
- **Quando só São Paulo falhou, sai só o endereço que voltou.** O domínio continua recebendo.

A lista de domínios que nunca são suprimidos inteiros ganhou uma categoria "revisado à mão". Quando alguém desfaz uma
supressão, o domínio entra nela na hora, e o próximo bounce dele não o suprime de novo.

## Resumo

| | |
|---|---|
| Bounces de domínio morto em 90 dias | **536**, de 86 domínios |
| Saíram pelos EUA / por São Paulo | 47 / 489 |
| **Com a regra nova, a carga suprimiria inteiros** | **11 domínios**, que falharam também pelos EUA |
| … e suprimiria só o endereço | 75 domínios (109 endereços): 69 que só falharam por São Paulo e 6 com entrega recente |
| Provedores públicos (Gmail, Outlook, UOL…) ou domínios da Luby | **nenhum** na lista |
| Pessoas em cadência viva nos 11 domínios | **4**, todas na *AI Legacy Modernization - Sem Porte - US - Out/26* (ativa) |

Em quem está no meio de uma cadência, o próximo e-mail para um domínio suprimido não sai. O passo é pulado e a
pessoa segue para o passo seguinte. Passos de LinkedIn não mudam.

## Recomendação e decisão

Dos 69 domínios que só falharam por São Paulo:

- **48 estão mortos de qualquer lugar.** O próprio servidor de nomes do domínio responde que:
  - o domínio não existe (11);
  - ele não tem servidor de e-mail (29 só têm site; 3 não têm nada);
  - ele não recebe e-mail (3);
  - o servidor de e-mail é inválido (1);
  - ou ele recusa a consulta (1).

  Essa resposta não depende de onde a pergunta sai.
- **21 têm servidor de e-mail funcionando ou não responderam do Brasil.** São empresas e órgãos grandes e vivos:
  Southern California Edison, condado de Santa Barbara, Thomas Jefferson University, Bonneville Power, Great American
  Insurance, Bread Financial, Essent, `hma.com` e outros.

| Opção | O que a carga faz | Domínios inteiros | Só o endereço | Pessoas em cadência viva afetadas |
|---|---|---|---|---|
| **A** (recomendada) | A regra nova, mais os 48 mortos de qualquer lugar (eles entram na carga como lista aprovada por você). Os 21 entram em "revisado à mão" | **59** | 27 domínios (60 endereços) | **13**, todas na Sem Porte |
| **B** | Só a regra nova | 11 | 75 domínios (109 endereços) | 4, todas na Sem Porte |
| **C** | Opção A, mas eu tiro ou ponho os domínios que você indicar | — | — | — |

**Por que A.** Os 48 não recebem e-mail de lugar nenhum. Deixá-los fora custa um bounce por pessoa nova carregada
desses domínios, e isso pesa na taxa da conta. Os 21 ficam protegidos: se um dia falharem também pelos EUA, só o
endereço sai.

**Decisão pedida:** A, B ou C.

Uma decisão continua em aberto, separada desta: o que fazer com o endereço nos domínios que receberam e-mail
recentemente (exceção "entrega recente"). Hoje o endereço que voltou é suprimido na hora. A review mostrou que, nesses
domínios, a falha costuma ser do domínio e não da caixa. Por exemplo, em `mt.gov` um dos 4 endereços que voltaram
recebeu depois. As alternativas são:

- suprimir o endereço já, como hoje;
- suprimir só no 2º bounce;
- não suprimir.

Nada disso foi mudado.

## Lista 1: os 11 domínios que falharam pelos dois servidores (a carga suprime em qualquer opção)

"Bounces SP / EUA" é quantos voltaram por cada servidor. "DNS hoje" é a consulta de 06/11, feita do Brasil.

| Domínio | Bounces SP / EUA | Pelos EUA | Por São Paulo | Último bounce | DNS hoje | Pessoas em cadência viva |
|---|---|---|---|---|---|---|
| greatriverfcu.org | 3 / 6 | falhou (6 de 6) | 0 entregues, 3 voltaram de 3 | 03/11 | sem resposta (do Brasil) | — |
| mysterious.xyz | 3 / 6 | falhou (6 de 6) | 0 entregues, 3 voltaram de 3 | 03/11 | só site, sem servidor de e-mail | — |
| vitrine.us | 3 / 6 | falhou (6 de 6) | 0 entregues, 3 voltaram de 3 | 04/11 | declara que não recebe e-mail | — |
| ltdfin.com | 5 / 3 | falhou (3 de 3) | 0 entregues, 6 voltaram de 6 | 10/10 | declara que não recebe e-mail | — |
| metamedia.global | 2 / 6 | falhou (6 de 6) | 0 entregues, 2 voltaram de 2 | 28/10 | só site, sem servidor de e-mail | Sem Porte: 1 |
| iridescenthotels.com | 2 / 5 | falhou (6 de 6) | 0 entregues, 2 voltaram de 2 | 05/11 | só site, sem servidor de e-mail | Sem Porte: 1 |
| choicepays.com | 0 / 6 | falhou (6 de 6) | — | 17/09 | só site, sem servidor de e-mail | Sem Porte: 1 |
| steepearth.com | 1 / 5 | falhou (6 de 6) | 0 entregues, 1 voltou de 1 | 27/10 | só site, sem servidor de e-mail | Sem Porte: 1 |
| speechvive.com | 3 / 1 | 5 entregues, 1 voltou, de 6 | 0 entregues, 3 voltaram de 3 | 05/11 | só site, sem servidor de e-mail | — |
| rimarcapital.com | 0 / 1 | falhou (1 de 1) | — | 12/09 | declara que não recebe e-mail | — |
| workspeis.com | 0 / 1 | falhou (1 de 1) | — | 04/09 | domínio não existe | — |

Caso para você saber: **`speechvive.com`** recebeu 5 e-mails pelos EUA até 23/09, depois voltou 1 pelos EUA e 3 por
São Paulo. Hoje só tem site. Parece um domínio que morreu em outubro.

## Lista 2: os 48 mortos de qualquer lugar (na opção A, suprimir o domínio inteiro)

Todos estão como "nunca enviado" pelos EUA, sem prova de vida. O DNS deles responde que não há servidor de e-mail.

| Domínio | Bounces SP / EUA | Pelos EUA | Por São Paulo | Último bounce | DNS hoje | Pessoas em cadência viva |
|---|---|---|---|---|---|---|
| atriawealth.com | 10 / 0 | nunca enviado | 0 entregues, 11 voltaram de 12 | 05/11 | só site, sem servidor de e-mail | Sem Porte: 1 |
| glowenergy.com | 9 / 0 | nunca enviado | 0 entregues, 9 voltaram de 9 | 05/11 | só site, sem servidor de e-mail | — |
| sonera.io | 9 / 0 | nunca enviado | 0 entregues, 9 voltaram de 9 | 06/11 | sem servidor de e-mail nem site | — |
| stealthstartup.com | 9 / 0 | nunca enviado | 0 entregues, 9 voltaram de 9 | 30/10 | só site, sem servidor de e-mail | — |
| tantiv4.com | 9 / 0 | nunca enviado | 0 entregues, 9 voltaram de 9 | 06/11 | só site, sem servidor de e-mail | — |
| vastly.is | 9 / 0 | nunca enviado | 0 entregues, 9 voltaram de 9 | 06/11 | domínio não existe | — |
| veritexbank.com | 9 / 0 | nunca enviado | 0 entregues, 9 voltaram de 9 | 30/10 | só site, sem servidor de e-mail | — |
| amerifirst.us | 8 / 0 | nunca enviado | 0 entregues, 8 voltaram de 8 | 05/11 | só site, sem servidor de e-mail | Sem Porte: 1 |
| dominiumadvisors.com | 8 / 0 | nunca enviado | 0 entregues, 8 voltaram de 8 | 05/11 | domínio não existe | Sem Porte: 1 |
| fennel.ai | 8 / 0 | nunca enviado | 0 entregues, 8 voltaram de 8 | 28/10 | só site, sem servidor de e-mail | Sem Porte: 1 |
| my-it-partners.com | 8 / 0 | nunca enviado | 0 entregues, 9 voltaram de 9 | 03/11 | domínio não existe | — |
| rooster.us | 6 / 0 | nunca enviado | 0 entregues, 7 voltaram de 8 | 04/11 | só site, sem servidor de e-mail | Sem Porte: 1 |
| keyinvestmentteam.com | 4 / 0 | nunca enviado | 0 entregues, 4 voltaram de 4 | 31/10 | só site, sem servidor de e-mail | — |
| sntnldigital.com | 4 / 0 | nunca enviado | 0 entregues, 4 voltaram de 4 | 21/10 | domínio não existe | — |
| southjerseyfcu.com | 4 / 0 | nunca enviado | 0 entregues, 4 voltaram de 4 | 16/10 | só site, sem servidor de e-mail | — |
| bostonharborgroup.com | 3 / 0 | nunca enviado | 0 entregues, 3 voltaram de 3 | 27/10 | só site, sem servidor de e-mail | — |
| chariotpayments.com | 3 / 0 | nunca enviado | 0 entregues, 3 voltaram de 3 | 28/10 | só site, sem servidor de e-mail | — |
| compound.finance | 3 / 0 | nunca enviado | 0 entregues, 3 voltaram de 3 | 28/10 | declara que não recebe e-mail | — |
| connorinsuranceagency.com | 3 / 0 | nunca enviado | 0 entregues, 3 voltaram de 3 | 23/10 | só site, sem servidor de e-mail | — |
| ebtc.com | 3 / 0 | nunca enviado | 0 entregues, 3 voltaram de 3 | 09/10 | sem servidor de e-mail nem site | — |
| element.fi | 3 / 0 | nunca enviado | 0 entregues, 3 voltaram de 3 | 27/10 | só site, sem servidor de e-mail | — |
| fbcs-inc.com | 3 / 0 | nunca enviado | 0 entregues, 3 voltaram de 3 | 27/10 | só site, sem servidor de e-mail | — |
| finotta.com | 3 / 0 | nunca enviado | 0 entregues, 3 voltaram de 3 | 03/11 | só site, sem servidor de e-mail | — |
| fizit.biz | 3 / 0 | nunca enviado | 0 entregues, 3 voltaram de 3 | 03/11 | servidor de nomes recusa (delegação quebrada) | — |
| icrcollect.com | 3 / 0 | nunca enviado | 0 entregues, 3 voltaram de 3 | 03/11 | só site, sem servidor de e-mail | — |
| jam.ai | 3 / 0 | nunca enviado | 0 entregues, 3 voltaram de 3 | 28/10 | só site, sem servidor de e-mail | — |
| joinfizz.com | 3 / 0 | nunca enviado | 0 entregues, 3 voltaram de 3 | 05/11 | só site, sem servidor de e-mail | — |
| leo.app | 3 / 0 | nunca enviado | 0 entregues, 3 voltaram de 3 | 28/10 | só site, sem servidor de e-mail | — |
| mfino.com | 3 / 0 | nunca enviado | 0 entregues, 3 voltaram de 3 | 29/10 | servidor de e-mail inválido | — |
| newfilending.com | 3 / 0 | nunca enviado | 0 entregues, 3 voltaram de 3 | 03/11 | só site, sem servidor de e-mail | — |
| nokto.ai | 3 / 0 | nunca enviado | 0 entregues, 3 voltaram de 3 | 24/10 | domínio não existe | — |
| onplatform.com | 3 / 0 | nunca enviado | 0 entregues, 3 voltaram de 3 | 24/10 | declara que não recebe e-mail | — |
| pulacapital.com | 3 / 0 | nunca enviado | 0 entregues, 3 voltaram de 3 | 27/10 | domínio não existe | — |
| siegeltech.io | 3 / 0 | nunca enviado | 0 entregues, 3 voltaram de 3 | 03/11 | só site, sem servidor de e-mail | — |
| stairsfinancial.com | 3 / 0 | nunca enviado | 0 entregues, 3 voltaram de 3 | 24/10 | só site, sem servidor de e-mail | — |
| vertosmed.com | 3 / 0 | nunca enviado | 0 entregues, 3 voltaram de 3 | 17/10 | só site, sem servidor de e-mail | — |
| walleyetechnologies.com | 3 / 0 | nunca enviado | 0 entregues, 3 voltaram de 3 | 31/10 | domínio não existe | — |
| warin.app | 3 / 0 | nunca enviado | 0 entregues, 3 voltaram de 3 | 31/10 | domínio não existe | — |
| wisdirect.com | 3 / 0 | nunca enviado | 0 entregues, 3 voltaram de 3 | 27/10 | só site, sem servidor de e-mail | — |
| xblock.ai | 3 / 0 | nunca enviado | 0 entregues, 3 voltaram de 3 | 27/10 | declara que não recebe e-mail | — |
| zollars.io | 3 / 0 | nunca enviado | 0 entregues, 3 voltaram de 3 | 27/10 | domínio não existe | — |
| bricklane.ai | 2 / 0 | nunca enviado | 6 entregues, 2 voltaram de 8 | 05/11 | só site, sem servidor de e-mail | Sem Porte: 1 |
| cuengage.com | 2 / 0 | nunca enviado | 0 entregues, 2 voltaram de 2 | 02/11 | só site, sem servidor de e-mail | Sem Porte: 1 |
| us-para.com | 2 / 0 | nunca enviado | 0 entregues, 2 voltaram de 2 | 16/10 | domínio não existe | — |
| daimler.com | 1 / 0 | nunca enviado | 0 entregues, 1 voltou de 1 | 06/10 | só site, sem servidor de e-mail | — |
| pmtechconsult.com | 1 / 0 | nunca enviado | 6 entregues, 1 voltou de 8 | 22/10 | só site, sem servidor de e-mail | Sem Porte: 1 |
| rungalileo.io | 1 / 0 | nunca enviado | 6 entregues, 1 voltou de 8 | 30/10 | domínio não existe | Sem Porte: 1 |
| test.com | 1 / 0 | nunca enviado | — | 18/09 | sem servidor de e-mail nem site | — |

Casos para você saber:

- **`bricklane.ai`, `pmtechconsult.com` e `rungalileo.io`** receberam 6 e-mails por São Paulo até meados de
  setembro. Depois voltaram, e hoje o domínio não tem servidor de e-mail ou não existe: são empresas que fecharam ou
  trocaram de domínio.
- **`daimler.com`** é a antiga Daimler (hoje Mercedes-Benz Group). O domínio só tem site.

## Lista 3: os 21 "revisado à mão" (na opção A, só o endereço; o domínio fica protegido)

Todos têm servidor de e-mail funcionando, ou não responderam do Brasil. Pelos EUA, nenhum falhou:

- 4 deles foram entregues 100% pelos EUA;
- os outros 17 nunca foram enviados pelos EUA.

| Domínio | Bounces SP / EUA | Pelos EUA | Por São Paulo | Último bounce | DNS hoje | Pessoas em cadência viva |
|---|---|---|---|---|---|---|
| hma.com | 93 / 0 | entregue (36 de 36) | 0 entregues, 93 voltaram de 94 | 06/11 | sem resposta (do Brasil) | Sem Porte: 4 |
| countyofsb.org | 46 / 0 | entregue (24 de 24) | 0 entregues, 46 voltaram de 46 | 04/11 | servidor de e-mail ativo (Proofpoint) | Sem Porte: 1 |
| sce.com | 21 / 0 | nunca enviado | 0 entregues, 21 voltaram de 21 | 15/10 | servidor de e-mail ativo (Proofpoint) | — |
| essent.us | 20 / 0 | nunca enviado | 0 entregues, 20 voltaram de 20 | 30/10 | sem resposta (do Brasil) | Sem Porte: 1 |
| jefferson.edu | 11 / 0 | nunca enviado | 0 entregues, 11 voltaram de 11 | 21/10 | servidor de e-mail ativo (próprio) | — |
| bpa.gov | 9 / 0 | nunca enviado | 0 entregues, 9 voltaram de 9 | 03/11 | servidor de e-mail ativo (Microsoft) | — |
| txcus.com | 9 / 0 | nunca enviado | 0 entregues, 9 voltaram de 9 | 04/11 | servidor de e-mail ativo (próprio/hospedagem) | — |
| breadfinancial.com | 6 / 0 | nunca enviado | 0 entregues, 6 voltaram de 6 | 13/10 | sem resposta (do Brasil) | — |
| pepsibottlingventures.com | 6 / 0 | nunca enviado | 0 entregues, 6 voltaram de 6 | 01/10 | servidor de e-mail ativo (Proofpoint) | Lote 2 (catch-all), pausada: 1 |
| reyrey.com | 6 / 0 | nunca enviado | 0 entregues, 6 voltaram de 6 | 03/11 | servidor de e-mail ativo (próprio) | — |
| adsenv.com | 3 / 0 | nunca enviado | 0 entregues, 3 voltaram de 3 | 15/10 | servidor de e-mail ativo (próprio/hospedagem) | — |
| apexcrypto.com | 3 / 0 | entregue (6 de 6) | 0 entregues, 3 voltaram de 3 | 28/10 | servidor de e-mail ativo (Microsoft) | — |
| fosaudit.com | 3 / 0 | nunca enviado | 0 entregues, 3 voltaram de 3 | 24/10 | servidor de e-mail ativo (Proofpoint) | — |
| gaijin.ru | 3 / 0 | nunca enviado | 0 entregues, 3 voltaram de 3 | 29/10 | servidor de e-mail ativo (próprio/hospedagem) | — |
| greatamericaninsurancegroup.com | 3 / 0 | nunca enviado | 0 entregues, 3 voltaram de 3 | 22/10 | servidor de e-mail ativo (Microsoft) | — |
| lvhn.org | 3 / 0 | nunca enviado | 0 entregues, 3 voltaram de 3 | 05/09 | servidor de e-mail ativo (o da Jefferson) | — |
| lynred-usa.com | 3 / 0 | nunca enviado | 0 entregues, 3 voltaram de 3 | 13/10 | servidor de e-mail ativo (próprio/hospedagem) | — |
| silverstatecu.com | 3 / 0 | nunca enviado | 0 entregues, 3 voltaram de 3 | 21/10 | servidor de e-mail ativo (Mimecast) | — |
| voidandkey.com | 2 / 0 | nunca enviado | 0 entregues, 2 voltaram de 2 | 06/10 | servidor de e-mail ativo (Zoho) | — |
| conwayregional.org | 1 / 0 | entregue (6 de 6) | 0 entregues, 1 voltou de 1 | 03/11 | servidor de e-mail ativo (Microsoft) | Sem Porte: 1 |
| elctechdev.com | 1 / 0 | nunca enviado | 6 entregues, 1 voltou de 7 | 05/11 | servidor de e-mail ativo (Microsoft) | Sem Porte: 1 |

Os 21 somam 51 endereços que voltaram. Na opção A, esses 51 saem da lista e os domínios continuam recebendo.

**Fora desta tarefa, mas é o maior efeito encontrado:** para essas empresas, nenhum e-mail das caixas `lubysoftware.*`
chega. São 0 de 46 para o condado de Santa Barbara, 0 de 94 para `hma.com` e 0 de 21 para a Southern California
Edison. Quem prospecta os EUA por essas caixas perde esses contatos e ainda sobe o bounce da conta. Vale uma tarefa
própria, com duas saídas possíveis:

- mudar a região dos domínios no Resend (exige recriar o domínio);
- fazer as campanhas para os EUA com as caixas `nearsmarter.com`.

## Lista 4: as 6 exceções por entrega recente (só o endereço, em qualquer opção)

Esses domínios receberam e-mail nosso nos 30 dias antes do último bounce ou depois dele.

| Domínio | Bounces SP / EUA | Pelos EUA | Última entrega antes | Entrega depois? | DNS hoje | Pessoas em cadência viva |
|---|---|---|---|---|---|---|
| mt.gov | 4 / 0 | entregue (12 de 12) | 04/11 | não | servidor de e-mail ativo (Proofpoint) | Sem Porte: 5 |
| acante.ai | 2 / 0 | nunca enviado | 20/10 | não | sem resposta (do Brasil) | — |
| flushingbank.com | 2 / 0 | nunca enviado | 15/10 | sim (2) | servidor de e-mail ativo (Mimecast) | Sem Porte: 1; FDE-US-A - Open Roles - US - Nov/26: 1 |
| cerebrae.com | 0 / 1 | 5 entregues, 1 voltou, de 6 | 11/08 | sim (6) | servidor de e-mail ativo (Google) | Sem Porte: 1 |
| conceptcompany.com | 1 / 0 | entregue (6 de 6) | 26/10 | não | sem resposta (do Brasil) | — |
| tcrest.com | 1 / 0 | 3 entregues, 1 voltou, de 4 | 05/08 | sim (3) | servidor de e-mail ativo (próprio/hospedagem) | — |

## A lista de domínios que nunca são suprimidos inteiros

São 135 domínios, porque `yahoo.co.in` entrou nesta revisão: era o único provedor público da base de leads (1 lead)
que faltava. Eles estão em quatro grupos, e a categoria "revisado à mão" começa vazia.

- **Globais (43):** gmail.com, googlemail.com, outlook.com, hotmail.com, live.com, msn.com, passport.com,
  windowslive.com, yahoo.com, ymail.com, rocketmail.com, icloud.com, me.com, mac.com, aol.com, aim.com, proton.me,
  protonmail.com, protonmail.ch, pm.me, gmx.com, gmx.net, mail.com, email.com, zoho.com, zohomail.com, yandex.com,
  yandex.ru, mail.ru, tutanota.com, tuta.io, fastmail.com, fastmail.fm, hey.com, hushmail.com, mailfence.com,
  inbox.com, qq.com, 163.com, 126.com, sina.com, naver.com, daum.net.
- **Brasileiros (22):** uol.com.br, bol.com.br, terra.com.br, ig.com.br, globo.com, globomail.com, r7.com,
  oi.com.br, zipmail.com.br, hotmail.com.br, outlook.com.br, live.com.br, yahoo.com.br, ibest.com.br,
  click21.com.br, superig.com.br, pop.com.br, itelefonica.com.br, brturbo.com.br, veloxmail.com.br, gmail.com.br,
  icloud.com.br.
- **Regionais (63):** provedores de acesso dos EUA (comcast.net, verizon.net, att.net, sbcglobal.net,
  bellsouth.net, cox.net, charter.net, earthlink.net, optonline.net, frontier.com, juno.com, netzero.net,
  roadrunner.com, rr.com, windstream.net, centurylink.net, q.com) e as versões nacionais dos grandes e os
  provedores da Europa, Canadá, México, Argentina, Austrália e Índia:
  - hotmail, outlook, live e yahoo em .co.uk, .fr, .es, .it, .de, .pt, .com.mx, .com.ar, .ca e .co.in;
  - web.de, gmx.de, t-online.de, orange.fr, wanadoo.fr, free.fr, laposte.net, sfr.fr, libero.it, virgilio.it,
    btinternet.com, sky.com, virginmedia.com, ntlworld.com, shaw.ca, rogers.com, sympatico.ca, bigpond.com,
    optusnet.com.au, terra.com, prodigy.net.mx, sapo.pt.
- **Da Luby (7):** luby.com.br, luby.co, lubysoftware.com, lubysoftware.com.br, lubysoftware.co, lubysoftware.tech,
  nearsmarter.com.

## Depois do "sim"

1. Pôr na lista "revisado à mão" os domínios que ficam protegidos. Na opção A, são os 21 da Lista 3.
2. Aplicar a carga. Na opção A, os 48 da Lista 2 entram junto, como domínios inteiros. A rotina de 10 minutos começa
   no mesmo instante em que a carga termina, sem buraco entre as duas.
3. Ligar a rotina, nesta ordem, e acompanhar a primeira hora:
   - nenhum e-mail sai para domínio suprimido;
   - uma reclamação de teste, enviada a um endereço interno, chega uma vez só ao canal.

   Se a rotina parar por mais de 30 minutos, ou perder o acesso ao canal, o próprio canal avisa.
4. Para desfazer um domínio a qualquer momento, basta pedir. Desfazer agora também põe o domínio em "revisado à mão",
   para ele não ser suprimido de novo no bounce seguinte.

## Como foi medido

- **Os números da carga** vêm do ensaio da própria carga com a regra nova, às 14:08 UTC de 06/11. Ele não gravou nada:
  conferi logo depois 0 supressões novas e cursor vazio.
- **"Pelos EUA" e "Por São Paulo"** vêm dos envios do motor nos últimos 120 dias para cada domínio, separados pela
  caixa que mandou, com o que foi entregue e o que voltou.
- **"Pessoas em cadência viva"** são as matrículas ativas, em espera ou suspensas por remetente, de leads com e-mail no
  domínio.
- **"DNS hoje"** é a consulta de 06/11 por volta das 13:15 UTC, feita do Brasil: resolvedor local e, para quem não
  respondeu, 8.8.8.8 e 1.1.1.1.
  - Resposta **autoritativa** (o domínio não existe, não tem servidor de e-mail ou declara que não recebe) vale de
    qualquer lugar.
  - **"Sem resposta (do Brasil)"** não prova nada. Pode ser o mesmo bloqueio de região, e só uma consulta feita dos
    EUA resolveria.
- **Nenhum endereço de pessoa aparece aqui.** Só domínios de empresa e nomes de campanha.
