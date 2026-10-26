# Mensagens da rodada de conexões — o que o usuário lê

Os blocos que a skill `campanha-conexoes` mostra. **O sentido é fixo; a forma pode variar** — troque a ordem de
uma frase, nunca tire uma informação, um aviso ou uma pergunta. `{chave}` é valor lido na hora (das receitas);
**nunca escreva um número de cor** num bloco que pede "sim": todo número de custo, tempo, pessoas, limite ou
teto sai da leitura daquela fase — nem o número de outra análise ou da documentação (na sessão real da 8.0, o custo do
piloto entrou de cor na tela de criar a análise).

Regra de linguagem: `como-falar-com-usuario.md` da skill-base. Nada de "rodada", "fase", "dry-run",
"enriquecer", "triagem", "token", "matrícula" ou nome de tabela na fala: aqui se diz **"a análise da sua rede"**, **"ler os
perfis"**, **"quem não pode entrar"**, **"simular"**, **"a mensagem aprovada"**, **"as pessoas da campanha"**. (A sessão real
da 8.0 mostrou "triagem" escapando para a fala em quatro respostas: o nome da etapa não é palavra do usuário.) O site é sempre **"o site da
empresa"** — nunca o nome do serviço que o lê, "crawl", "Markdown" ou "provedor"; o serviço de IA é "o serviço de
IA", sem nome.

As chaves de custo e tempo do bloco `CUSTO-E-TEMPO-PERFIS` saem do plano (receitas §4): `{custo_maximo_perfis}` =
`perfis_usd` + `empresas_pior_caso_usd`; `{site_usd}`, `{site_margem_reserva_usd}` e `{total_pior_caso_usd}` de
`custo_projetado`; `{tempo_perfis}` de `tempo_medido.segundos_estimados`; `{tempo_sites}` de `site.tempo_estimado_s`;
`{site_mais_espera_ate_min}` de `site.mais_espera_do_cron_ate_min`. `{teto_sugerido}`: a conta está na receita §4 (passo 2
para `TETO-NAO-CABE`, passo 7 para `SITE-TETO`) — nunca de cabeça.

---

## `ABERTURA`

> Vou cruzar a sua rede de conexões do LinkedIn com **uma oferta** da Luby e montar uma campanha de mensagens
> **assinada por você**. São duas paradas para você revisar:
>
> 1. **quem serve** — uma planilha com as pessoas que têm a ver com a oferta, a nota de cada uma e o porquê;
> 2. **o que vai ser dito** — a mesma planilha com a mensagem de cada pessoa, para você ler e reescrever.
>
> Nada é enviado sem o seu "sim" depois das duas. Ler a sua lista de conexões não visita ninguém, e a leitura
> dos perfis é feita **sem usar a sua conta**: ninguém é notificado e os seus limites do LinkedIn ficam
> intactos. Também leio **o site da empresa** de cada pessoa, para a nota e a mensagem poderem falar da empresa — sempre
> com o trecho de onde veio, para você conferir. Dá para parar a qualquer momento e continuar depois de onde parou.

## `RETOMAR`

> Achei uma análise em andamento: **{oferta}** na rede de **{conta}**, criada por {criado_por} em {data}. Ela
> está em: **{etapa_em_portugues}**. Quer **continuar daí** ou **começar outra**?

## `CONTA`

> De qual perfil do LinkedIn vem a rede? **As mensagens saem desse mesmo perfil** — são as conexões dele.
>
> | Perfil | Mercado | Mensagens por dia | Campanhas no ar nesse perfil |
> |---|---|---|---|
> | {display_name} | {Brasil/EUA} | {daily_message_cap} | {campanhas_no_ar} |
>
> Sugestão: **{conta_sugerida}** ({motivo da sugestão}). Qual?

## `JANELA`

> As mensagens saem **de {dias}, das {inicio}h às {fim}h no horário de {cidade do fuso}** — é o horário
> comercial do mercado desse perfil. No LinkedIn esse horário é do perfil, não da campanha: para outro
> horário, a saída é usar outro perfil. Pode ser assim?

## `OFERTA`

> Qual oferta vamos cruzar com a rede? Uma por vez.
>
> | Oferta | Setores | Países | Versão |
> |---|---|---|---|
> | {name} | {setores_em_portugues} | {paises_em_portugues} | {version} |
>
> Sugestão: **{oferta_sugerida}**. Se quiser, também dá para **cadastrar uma oferta nova**, **editar** uma
> dessas ou **tirar uma do catálogo**, aqui mesmo.

## `OFERTA-CAMPOS`

> Para a oferta entrar no catálogo eu preciso destas informações — {só as que faltam}:
>
> - um **nome curto**;
> - **o que ela resolve**, em uma ou duas frases (é o que a mensagem pode dizer sobre a oferta);
> - **os setores** em que ela serve — eu mostro a lista e você escolhe;
> - **os países** que ela atende;
> - **o tamanho mínimo da empresa** em cada país, em número de funcionários (se não houver mínimo, tudo bem);
> - **os cargos que decidem** a compra e, se quiser, **os que influenciam**;
> - **os sinais de que a pessoa ou a empresa tem a ver** — para cada um, **onde ele aparece** (no perfil da pessoa, no
>   cadastro da empresa ou no site da empresa) e se é um sinal **forte** ou **médio**. Sinal só soma: quem não tem nenhum não
>   perde nota por isso;
> - **quando ela não serve** — escrito como **algo que se vê** ("a empresa vende desenvolvimento sob demanda"), nunca como a
>   falta de alguma coisa ("sem sinal de legado");
> - um **apelido** sem acento e com hífen (ex.: `modernizacao-de-legado`) — eu sugiro um.

## `OFERTA-CONFIRMA`

> É assim que a oferta fica no catálogo ({criar uma oferta nova / editar a oferta que já existe com esse apelido}):
>
> | Campo | Como ficou |
> |---|---|
> | Apelido (não muda depois) | {id} |
> | Nome | {name} |
> | O que resolve | {resolve} |
> | Setores | {setores_em_portugues} |
> | Países | {paises_em_portugues} |
> | Tamanho mínimo da empresa | {porte_minimo_em_portugues} |
> | Cargos que decidem | {cargos_decidem} |
> | Cargos que influenciam | {cargos_influenciam} |
> | Sinais (onde aparece, peso) | {sinais_em_portugues} |
> | Quando não serve | {contraindicacoes} |
>
> {Se for edição:} O que muda em relação à versão de hoje: {campo: antes → depois, só os que mudaram}.
>
> **A mudança vale da próxima análise em diante**: análises que já começaram e campanhas no ar continuam com
> a versão de quando nasceram. Posso gravar?

## `OFERTA-DESATIVAR`

> Tirando **{name}** do catálogo, ela deixa de aparecer para análise nova. **Não apago nada**: {rodadas_em_andamento}
> análise(s) que já usam essa oferta, e as campanhas delas, seguem como estão. Posso tirar?

## `IDIOMA`

> Em qual idioma as mensagens saem — **português** ou **inglês**? Pelo mercado do perfil, seria
> **{idioma_sugerido}**. Vale para a análise inteira: quem não encaixa nesse idioma você tira na primeira
> planilha e fica para outra análise.

## `TETO-E-CORTE`

> Duas decisões antes de começar:
>
> - **Teto de gasto:** US$ {teto_padrao} para **ler os perfis e o site das empresas** (inclusive a IA que lê os sites).
>   Quanto os sites vão custar eu só sei depois de ler a sua lista de conexões: mostro o número antes de gastar qualquer
>   coisa e, se não couber, a gente decide ali. O teto não muda depois que a análise é criada. Se o custo chegar perto
>   durante a leitura, eu paro e pergunto. **A nota e as mensagens não param no teto**: o custo de cada uma eu mostro antes
>   de rodar, e ele entra no gasto da análise. Mantém?
> - **Nota mínima:** cada pessoa recebe uma nota de 0 a 100 de aderência à oferta. Sugiro **{corte_padrao}**
>   como ponto de corte — você vê quantas passam em cada nota antes de decidir, e muda depois sem pagar de novo.
>
> E quem fica como responsável por essa análise? (vai no registro, para o time saber de quem é)

## `REDE`

> Li a sua lista de conexões: **{itens} pessoas**. Ninguém foi visitado. Posso guardar essa lista para seguir?

## `QUEDA-SUSPEITA`

> A sua rede veio com **{a_menos} pessoas a menos** do que da última vez. Pode ser que elas tenham saído mesmo,
> ou que o LinkedIn tenha devolvido a lista incompleta. Quer que eu **leia de novo**, ou **elas saíram mesmo**?

## `CUSTO-E-TEMPO-PERFIS`

> Para saber cargo, histórico e empresa de cada pessoa, eu leio os perfis **sem usar a sua conta**. E, no mesmo "sim",
> leio **o site da empresa** de cada uma — o que ela faz, se é concorrente da Luby, se tem a ver com a oferta —, para a nota
> e a mensagem poderem falar da empresa, sempre com o trecho do site de onde veio.
>
> | Item | Valor |
> |---|---|
> | Perfis a ler | {a_buscar} (mais {retentar} para tentar de novo) |
> | Perfis já lidos antes (sem custo) | {reuso} |
> | Custo máximo da leitura dos perfis | US$ {custo_maximo_perfis} |
> | Sites das empresas a ler | {site.a_ler} — {site.reuso} já lidos antes (sem custo), {site.empresas.sem_site_no_cadastro} empresas sem site no cadastro |
> | Estimativa da leitura dos sites | US$ {site_usd} — estimativa; o limite é o teto |
> | Folga que a leitura dos sites precisa no teto (não é gasto) | US$ {site_margem_reserva_usd} |
> | Total que precisa caber no teto | US$ {total_pior_caso_usd} |
> | Já gasto nesta análise | US$ {gasto_usd} de US$ {teto_usd} |
> | Tempo dos perfis | {tempo_perfis}, mais até {mais_espera_do_cron_ate_min} minutos de espera |
> | Tempo dos sites | {tempo_sites} — a leitura começa logo depois do seu "sim" (se outra análise estiver lendo, depois dela); um site que precise ser tentado de novo pode esperar até {site_mais_espera_ate_min} minutos, e quando você voltar eu adianto |
>
> O custo dos perfis é o máximo: conta uma empresa nova para cada pessoa, e na prática costuma ser menos. O dos sites é
> uma estimativa: cada site só começa se couber no teto, e **se o teto acabar no meio eu paro e pergunto**. Empresa sem
> site, ou com o site fora do ar, **não conta contra ninguém**: a pessoa segue com o que o LinkedIn mostra. Posso começar?
> Você pode sair e voltar: eu continuo de onde parou.

## `TETO-NAO-CABE`

> O total para ler os perfis e os sites (**US$ {total_pior_caso_usd}**) não cabe no que sobra do teto desta análise
> (**US$ {saldo_usd}** de US$ {teto_usd}). O teto não sobe depois de criado. Duas saídas:
>
> - **Começar de novo com um teto maior** — sugiro **US$ {teto_sugerido}**, e é o que eu recomendo. Esta análise fica
>   parada como está, sem gasto.
> - **Começar com este teto** — leio os perfis e os sites até o teto acabar; quando acabar, eu paro e pergunto se seguimos
>   sem os sites que faltaram. A estimativa dos sites é US$ {site_usd}.
>
> **O que muda sem o site:** sem o site lido, **eu não consigo ver se a empresa é concorrente da Luby** — quem trabalha num
> concorrente só sai se você tirar na planilha (a coluna "Concorrente (pelo site)" fica vazia) —, e a nota e a mensagem dessas
> pessoas ficam só com o que o LinkedIn mostra. Por isso sugiro o teto maior; seguir com este teto faz sentido numa rede
> pequena, que você vai revisar linha a linha.
>
> Qual prefere?

## `SITE-PAROU`

> A leitura dos sites **parou** ({parada_em}): {o_que_parou}. É do nosso lado, não seu, e nada se perdeu: os {pendentes} sites
> que faltam esperam na fila, sem custo. Quem mantém a ferramenta precisa resolver (código para passar a eles: {motivo}).
>
> Já resolveram? Se sim, eu religo a leitura agora — e se o problema continuar, ela para de novo logo na primeira empresa e
> eu te aviso. Posso religar?

`{o_que_parou}` sai do `servico` e da `causa` que o religar simulado devolve (receitas §4, passo 7): "o serviço que lê os
sites ficou sem crédito", "o serviço de IA recusou o acesso da nossa conta", "o serviço de IA não está atendendo o pedido" — e,
com `servico` e `causa` vazios (o motivo genérico de configuração), **"um serviço que a leitura usa parou de atender"**.

## `SITE-TETO`

> O teto desta análise acabou com **{sem_saldo} sites** ainda sem ler (gasto: US$ {gasto_usd} de US$ {teto_usd}). Duas
> saídas:
>
> - **Começar uma análise nova com teto maior** — sugiro **US$ {teto_sugerido}**, e é o que eu recomendo. O que já foi lido
>   (perfis e sites) é aproveitado sem pagar de novo; a leitura que falta desta eu encerro, e esta análise fica na lista das
>   abertas, sem gasto.
> - **Seguir sem esses sites** — nada mais é gasto com sites nesta análise.
>
> **O que muda sem o site:** sem o site lido, **eu não consigo ver se a empresa é concorrente da Luby** — quem trabalha num
> concorrente só sai se você tirar na planilha (a coluna "Concorrente (pelo site)" fica vazia) —, e a nota e a mensagem dessas
> pessoas ficam só com o que o LinkedIn mostra.
>
> Qual prefere?

## `QUEM-NAO-ENTRA`

> Antes de dar nota, tirei quem não pode entrar:
>
> | Motivo | Pessoas |
> |---|---|
> | {motivo_em_portugues} | {n} |
>
> Seguem para a nota: **{aprovados}**. {Se houver concorrente:} Quem trabalha em **concorrente da Luby** — a empresa vende
> o mesmo que a Luby, pelo que o site dela mostra — é o único corte que vem do site; os nomes estão na lista de quem ficou de
> fora, com a confiança da leitura. **Esse corte não volta pela planilha** — se você discordar de algum, me diga qual.
> Marquei também, **sem tirar**: {ja_respondeu} que já responderam a alguma campanha, {em_campanha} que estão em outra
> campanha agora e {nao_e_bom_alvo} cuja empresa o site diz não ser bom alvo para a Luby — você decide na planilha, com o
> motivo do lado.
> {Se limites.leads_opt_out_sem_linkedin > 0:} Um limite: {leads_opt_out_sem_linkedin} pessoas pediram para
> não ser contatadas só por e-mail, sem o LinkedIn no cadastro — se alguma delas estiver na sua rede, eu não
> tenho como reconhecer.

## `CUSTO-NOTA`

> Agora a IA lê o perfil de cada uma das **{restantes}** pessoas e dá uma nota de aderência à oferta, com uma
> frase dizendo por quê. Custo estimado: **US$ {projetado_usd}** ({base_da_projecao}). Posso rodar?

## `CORTE`

> Notas prontas. Com a nota mínima em **{corte}**, **{passam} pessoas** passam. Simulei outras:
>
> | Nota mínima | Passam |
> |---|---|
> | {corte_simulado} | {passam_simulado} |
>
> Qual fica? Dá para mudar até você abrir a planilha.

## `EM-CAMPANHA`

> **{em_campanha} pessoas** da lista já estão em outra campanha da Luby agora. Elas aparecem na planilha com o
> nome da campanha, na coluna "Em outra campanha". Sugestão: **deixar na planilha e você decide linha a linha**
> — apagar a linha tira a pessoa. Prefere assim, ou quer tirar todas de uma vez? (No Google Sheets: filtre a
> coluna "Em outra campanha" pelas que não estão vazias e apague essas linhas.)

## `PLANILHA-1`

> A planilha está em **{caminho_do_arquivo}** — **{linhas} pessoas**, da maior nota para a menor.
>
> 1. Abra no **Google Sheets** (Arquivo → Importar → Fazer upload).
> 2. **Para tirar alguém, apague a linha inteira.** Dá para mudar a nota e a justificativa; as outras colunas
>    são só para leitura. **Não apague a coluna `#id`** — é por ela que eu reconheço cada pessoa.
> 3. Baixe de volta: **Arquivo → Fazer download → Valores separados por vírgula (.csv)** e me diga onde salvou.
>
> Seis colunas vêm **do site da empresa** (todas com "(pelo site)" no nome), logo depois de **Porte**:
>
> - **Setor** — o ramo da empresa pelo que o site diz (e qual site foi lido, se o cadastro levou a outro endereço);
> - **Potencial cliente** — se a empresa poderia comprar da Luby;
> - **Concorrente** — se ela vende o mesmo que a Luby, com a confiança da leitura;
> - **Bom alvo** — sim ou não, com o motivo e a confiança;
> - **Países** — onde ela diz que atua;
> - **Ofertas que encaixam** — começa pela oferta desta análise ("… (oferta desta análise): aderência alta", ou "não
>   encaixa") e depois traz as outras ofertas da Luby que encaixam.
>
> **Célula vazia quer dizer "não dá para saber"** (a empresa não tem site, o site não abriu ou não disse) — nunca "não".
> O **Porte** diz se a empresa alcança o tamanho mínimo da oferta, do jeito que a nota viu. **Essas colunas do site e o Porte
> são só para ler: mudar nelas não muda nada.**
>
> Quer ver também **quem ficou de fora e por quê**? Eu gero a lista completa.

## `RELATO-REVISAO`

> Simulei a sua planilha:
>
> | O que aconteceu | Pessoas |
> |---|---|
> | Ficaram como estavam | {iguais} |
> | Você mudou nota ou justificativa | {editadas} |
> | Você tirou | {removidas} |
> | Voltaram (estavam abaixo da nota) | {reincluidas} |
> | Não entraram — preciso de você | {pendentes} |
>
> {as linhas que não entraram, pelo número da linha, com o motivo em português}
> {Se veio alguma coluna só de leitura:} As colunas do site, o Porte e os trechos do site são só para ler — o que mudou
> nelas não conta e não mudou nada.
> Posso aplicar?

## `REMOCAO-EM-MASSA`

> Essa planilha **tira {removidas} das {na_revisao} pessoas** — mais da metade. É isso mesmo? Se for, eu
> aplico; se não, confira se o arquivo é o certo.

## `APAGAR-COPIAS`

> Pronto, apliquei. Eu já apaguei o arquivo do nosso servidor. {Se o servidor avisou que não conseguiu agora:
> "O arquivo sai do nosso servidor na limpeza automática, em até 24 horas."} **A cópia no seu Google Drive e o
> arquivo no seu computador são seus**: como têm nome e cargo de pessoas da sua rede, apague os dois quando não
> precisar mais.

## `VOZ-EXEMPLOS`

> Para a mensagem soar como você, eu monto um **cartão de voz**: como você abre, fecha, o tamanho e o tom. Ele
> sai dos seus posts no LinkedIn e de exemplos que você me mandar. **Mande mensagens que você escreveu para
> conexões** (duas ou três bastam) — post de LinkedIn é outro jeito de escrever, e o cartão sai com cara de
> anúncio. Ler os seus posts usa uma leitura da sua conta, só uma.

## `VOZ-CARTAO`

> É assim que eu entendi a sua voz:
>
> | Campo | Como ficou |
> |---|---|
> | Tom | {tom} |
> | Tratamento | {tratamento} |
> | Abertura | {abertura} |
> | Fechamento | {fechamento} |
> | Tamanho | {tamanho} |
> | Vocabulário | {vocabulario} |
> | Evita | {evita} |
> | Frases de exemplo | {exemplos_de_frase} |
>
> Usei {posts_usados} posts seus e {exemplos_colados} exemplos. **Aprova esse cartão?** Ele fica guardado e é
> usado nas próximas análises também, até você aprovar outro.

## `COPY-PARAMETROS`

> Quantas mensagens cada pessoa recebe, e qual o tamanho máximo de cada uma? Sugiro **2 mensagens** de até
> **600 caracteres** (a IA mira mais curto). A mensagem trata a pessoa como alguém que já te conhece, só afirma
> o que está no perfil dela e, sobre a empresa, o que está num trecho do site da empresa (que você confere na planilha),
> sem emoji, sem hashtag e sem link. Custo estimado: **US$ {projetado_usd}** ({base_da_projecao}). Posso escrever?

## `SEM-MENSAGEM`

> Escrevi as mensagens de **{com_texto} pessoas**. **{sem_lastro}** ficaram sem mensagem porque eu não achei como
> escrever sem afirmar algo que o perfil e o site da empresa não dizem. {Se houver:} Outras {ia_indisponivel} ficaram sem
> mensagem porque a IA não respondeu.
> Essas pessoas **ficam fora desta campanha**: a planilha das mensagens não as traz, e eu não envio texto que não passou
> nas regras. Se quiser falar com alguma delas, dá para escrever direto pelo LinkedIn, fora da campanha. Sigo sem elas?

## `PLANILHA-2`

> A planilha com as mensagens está em **{caminho_do_arquivo}** — **{linhas} pessoas**, uma coluna por mensagem.
>
> **O texto que você aprovar é o texto que sai, letra por letra.** Reescreva o que quiser; apague a linha para
> tirar a pessoa. Não use emoji, hashtag, chaves `{ }`, e não comece a mensagem com `=`, `+`, `-` ou `@`.
> Baixe de volta pelo Google Sheets (**Arquivo → Fazer download → .csv**) — o Excel comum troca por "?" o que
> não é do português.
>
> Logo antes das mensagens está a coluna **"Trechos do site (para conferir a mensagem)"**: o que o site da empresa diz e
> que a mensagem pode citar, com o endereço da página e o dia em que eu li o site. **Confira cada coisa que a mensagem afirma
> sobre a empresa contra esses trechos — e contra a data**: o que o site conta como novidade pode ser antigo. Se a coluna
> estiver vazia, a mensagem não tinha nada do site para citar; se ela falar da empresa mesmo assim, reescreva. Essa coluna
> é só para ler.

## `CADENCIA-E-NOME`

> Falta montar a campanha:
>
> - **Intervalo entre as mensagens:** sugiro **{intervalo_sugerido} dias úteis** entre uma e outra. Se a pessoa
>   responder, eu paro as próximas com ela. Mantém?
> - **Nome da campanha:** sugiro **{nome_sugerido}**. Pode ser?

## `TETO-DIARIO`

> O seu perfil manda até **{mensagens_por_dia} mensagens por dia**, somando todas as campanhas dele
> ({outras_campanhas} no ar agora). Com {mensagens_total} mensagens, a lista acaba em **{dias_uteis_sozinha}
> dias úteis** se esta campanha estiver sozinha, ou **{dias_uteis_dividindo}** dividindo com as outras — é uma
> estimativa. Esse limite protege o seu perfil, e eu não subo ele para a campanha andar mais rápido. Seguimos
> com esse ritmo?

## `RESUMO-ATIVACAO`

> **Antes de colocar no ar — confira, porque mensagem enviada não volta.**
>
> | Item | Como ficou |
> |---|---|
> | Perfil que envia | {conta.nome} |
> | Oferta | {oferta.nome} (versão {oferta.versao}) |
> | Pessoas na campanha | {pessoas.carregadas} |
> | Idioma | {idioma} |
> | Mensagens | {cadencia.toques}, com {cadencia.intervalos_dias_uteis} dias úteis entre elas |
> | Horário | {janela} |
> | Mensagens por dia (do perfil) | {teto_diario.mensagens_por_dia} — hoje restam {teto_diario.restam_hoje} |
> | A lista acaba em | {esgota_em.dias_uteis_sozinha} dias úteis (ou {esgota_em.dias_uteis_dividindo} dividindo com outras campanhas) |
> | Ficaram de fora | {suprimidos.pessoas}, por: {suprimidos.por_motivo} |
> | Estão em outra campanha agora | {em_outra_campanha.agora.pessoas} (quando separei quem não podia entrar, eram {em_outra_campanha.pessoas}) |
>
> **Conferência das mensagens** (é ela que garante que sai exatamente o que você aprovou):
>
> | Conferência | Resultado |
> |---|---|
> | Mensagens conferidas como texto aprovado | {passos_template} de {cadencia.toques} |
> | Pessoas que receberiam mensagem vazia ou cortada | {bloqueia} |
> | Mensagens ligadas ao texto aprovado | {tokens_em_quantidade} de {cadencia.toques} |
> | Maior mensagem × limite | {maior_texto} de {msg_char_limit} caracteres, por mensagem |
> | Pediram para parar depois da montagem | {reconferencia.a_parar} |
>
> **Mensagem enviada no LinkedIn não volta** — não dá para apagar nem editar depois.
>
> **Pausar interrompe só o que ainda não saiu.** O que já foi enviado continua na conversa da pessoa.
>
> **A campanha está pausada e continua pausada** até você dizer "sim". Posso colocar no ar?

## `ATIVADA`

> Está no ar. As mensagens começam a sair no próximo horário comercial do seu perfil ({janela}). Para
> acompanhar, peça "como está a campanha {nome}". Para parar, peça "pausa a campanha {nome}" — lembrando que
> pausar segura só o que ainda não saiu.

## `NAO-CONTATAR`

> Anotado: **{pessoa} não recebe mais nada desta campanha**, e fica de fora das próximas análises da sua rede.
> {Se já recebeu mensagem:} O que já foi enviado não volta.
> {Se `outras_campanhas` não vazio:} Atenção: ela também está em **{campanha}**, uma campanha da Luby que não é
> desta análise — esse pedido **não** a tira de lá. Quem mantém a ferramenta consegue parar; quer que eu avise?

## `PESSOA-NAO-ENCONTRADA`

> Não achei essa pessoa na sua rede nem nesta análise. O link é este: {link}? Se for, eu anoto mesmo assim — ela
> fica de fora das próximas análises —, mas confere antes: um link errado deixaria a pessoa certa recebendo.

## `ERRO`

Pela `natureza` (receitas §0), sempre com a saída na mesma frase:

> - `transitorio`: "O {LinkedIn / serviço que lê os perfis / banco} não respondeu agora. Nada se perdeu — tento
>   de novo em alguns minutos."
> - `conta`: "O LinkedIn recusou o acesso ao perfil {conta}. É preciso **reconectar** esse perfil (não criar
>   outro) — quem cuida das contas faz isso. Depois, eu continuo de onde parei."
> - `configuracao`: "Isso é um problema do nosso lado, não seu. Avise quem mantém a ferramenta, com este
>   código: {motivo}. A análise fica parada onde está, sem perder nada."
> - `dado`: o `o_que_fazer` da receita, em português, sem o nome técnico.
> - `provedor`: "O serviço respondeu algo estranho. Tento mais uma vez; se repetir, aviso quem mantém a
>   ferramenta."
