# Mensagens em pt-BR da lista de ligação (blocos canônicos)

Os textos que o usuário lê na skill `lista-cold-call`. **Reproduza o bloco, ajustando números e nomes** — cada
frase marcada com ⛔ obrigatório existe porque a falta dela já produziria um mal-entendido sobre quem ligar.

Os números entre `{chaves}` são as chaves do resumo da leitura (`receitas-cold-call.md §1`). Use-os como
vieram: não some, não arredonde e não recalcule a partir das linhas.

## Regras de forma

- Legível em **terminal**: texto e tabela simples, sem depender de cor.
- **Número sempre com rótulo** ("41 com telefone"), nunca solto. Zero é zero e aparece como zero.
- Linha cujo número é zero pode ser encurtada, mas a **tabela de faixas sai sempre inteira**, com as quatro
  faixas e as três janelas.

## Nunca diga / diga assim

| ⛔ Nunca | ✅ Diga |
|---|---|
| "view", "tabela" e "coluna" **do banco**, `ob_cold_call_*`, "SQL", "consulta ao banco" | "a fila de ligação" / "a lista". ("Coluna" **da planilha** pode e deve: é o que a pessoa vai ver.) |
| "RPC", "dry-run", "simulação em modo seco" | "deixa eu conferir antes de registrar" |
| "pk", "uuid", "identificador" | (nada — é bastidor) |
| "lote", "batch" | "o rótulo desta lista" |
| "régua", "score", `pts_30d` | "pontos nos últimos 30 dias" |
| `ligar_urgente`, `cadencia` | "ligar urgente", "cadência" |
| `nao_tentado`, `pendente`, `nao_encontrado` | "ainda não buscado", "busca em andamento", "a busca não encontrou" |
| "md5", "hash", "BOM" | "conferi a planilha contra o banco" |
| "filtro de robô", "user agent" | "aberturas automáticas (dos programas de segurança de e-mail) não contam" |
| "enriquecimento", "Apollo" | "a busca de telefone, que roda à parte" |
| "antigo" como sinônimo de "já ligado" | "já saiu numa lista anterior" |
| "artifact", "template", "HTML", "modelo da página" | "o painel" / "a página" |

---

## `COMO-PONTUA` — abre a primeira resposta de cada geração, acima do resumo

> **Como a pontuação funciona** (só sinal real)
> - 3 ou mais aberturas de e-mail: **2 pontos**
> - abriu em 2 ou mais dias diferentes: **+1**
> - abriu 2 ou mais e-mails diferentes: **+1**
> - clicou em algum link do e-mail: **3 pontos**
> - aceitou o convite no LinkedIn: **2 pontos**, só se também abriu e-mail de verdade
>
> Abertura e clique automáticos não contam: feitos em menos de 5 minutos do envio ou pelo leitor de
> privacidade da Apple.
>
> **As três janelas.** A mesma conta é feita três vezes, cada uma só com os sinais do período:
> - **30 dias** — define a faixa e a ordem da lista: **5+ ligar urgente · 4 ligar · 3 aquecer · até 2
>   cadência**. Quem não deu sinal real em 30 dias não entra na lista.
> - **14 dias** e **7 dias** — mostram quem continua quente agora. Em branco quer dizer nenhum sinal real
>   no período; zero quer dizer que teve sinal, mas não somou ponto.
>
> Exemplo: 4 pontos em 30 dias e em branco em 7 é alguém que esquentou há mais de uma semana e esfriou; 4
> nas três janelas está quente agora.

- ⛔ **obrigatório:** inteiro, em toda geração, **no topo** da primeira resposta depois da leitura, acima do
  `RESUMO` (`SKILL.md`, passo 3) — inclusive quando o mercado vem vazio ou a fila está vazia. Só a pergunta do
  mercado (`ARGUMENTO-INVALIDO`) e o erro de leitura (`FILA-INDISPONIVEL`) saem sem ele. Não dependa de
  escrever o bloco antes de chamar a leitura: numa rodada de teste ele foi pulado assim.
- **O sentido é fixo; a forma, não** (decisão do dono, 14/10/2026, D38). Pode partir uma frase, trocar
  travessão por dois-pontos ou mudar uma palavra. **Nunca** mude os números (2, +1, +1, 3 e 2 pontos; 5
  minutos; os cortes 5+, 4, 3 e até 2), as regras (só sinal real conta, e o leitor de privacidade da Apple não
  conta; o aceite do LinkedIn só soma com abertura real; 30 dias define faixa e ordem; 14 e 7 mostram quem
  continua quente; em branco não é zero) nem deixe um desses itens de fora. Não acrescente regra e não
  acrescente exemplo com pessoa da lista. Sem `{chaves}`: o conteúdo é o mesmo para Brasil, EUA ou os dois.
- Os números são os da régua. Se ela mudar, este bloco muda junto com os cortes da consulta
  (`receitas-cold-call.md §1`).

## `RESUMO` — depois de ler a fila

> **Lista de ligação — {Brasil / EUA / Brasil e EUA} — {gerado_em}**
>
> **{pessoas_na_lista} pessoas** deram sinal real de interesse nos últimos 30 dias, da mais quente para a
> mais fria.
>
> | Faixa | Últimos 30 dias | Últimos 14 dias | Últimos 7 dias |
> |---|---|---|---|
> | Ligar urgente | {ligar_urgente} | {ligar_urgente} | {ligar_urgente} |
> | Ligar | {ligar} | {ligar} | {ligar} |
> | Aquecer | {aquecer} | {aquecer} | {aquecer} |
> | Cadência | {cadencia} | {cadencia} | {cadencia} |
> | **Pessoas com sinal no período** | **{pessoas_com_sinal}** | **{pessoas_com_sinal}** | **{pessoas_com_sinal}** |
>
> - **Mercado:** Brasil {br} · EUA {us}
> - **Novas nesta lista:** {novas} · **já saíram numa lista anterior:** {antigas}, das quais
>   **{subiram_de_faixa} subiram de faixa** desde então
> - **Telefone:** {com_telefone} com telefone ({N}% da lista) · {sem_telefone} sem ({busca_em_andamento}
>   com busca em andamento, {ainda_nao_buscado} ainda não buscadas, {busca_nao_encontrou} que a busca não
>   encontrou)
> - **Com ponto de atenção:** {com_ponto_de_atencao} ({empresa_bloqueada} de empresa na lista de bloqueio,
>   {hubspot} com conversa comercial já registrada, {telefone_nao_ligar} com telefone em lista de não-ligar,
>   {mercado_a_confirmar} com mercado a confirmar)

- O resumo **não repete a régua**: o que vale cada sinal, os cortes das faixas e o que as janelas querem
  dizer já saíram no `COMO-PONTUA`, no começo. Aqui vão só os números desta lista.
- A linha **Mercado** só aparece quando a lista é dos dois mercados.
- A porcentagem com telefone vem pronta no resumo: use a que veio, não calcule.
- Os quatro tipos de ponto de atenção podem somar mais que o total, quando a mesma pessoa tem dois avisos.
- ⛔ **A marca de não-ligar não cobre todo telefone.** Ela só existe para os números que a busca automática
  trouxe a partir de 14/10/2026; os mais antigos, e os que já estavam na base, não têm marca nenhuma. Por
  isso, logo depois da linha de ponto de atenção, escreva sempre: *"A marca de não-ligar só existe para os
  números trazidos pela busca automática desde 14/10/2026: telefone sem esse aviso não quer dizer
  liberado."* Sem a frase, "0 com telefone em lista de não-ligar" é lido como "pode ligar para todos".
- ⛔ **obrigatório:** as quatro faixas nas três janelas, mesmo com zeros. É por ela que o comercial decide
  por onde começar.
- Se a maior parte está em Cadência, diga logo abaixo: *"A lista é longa e a maior parte é fria:
  {cadencia} das {pessoas_na_lista} estão na faixa mais baixa. Quem ligar começa pelo topo da lista."*
- Se `subiram_de_faixa` for maior que zero, destaque: *"{n} pessoas que já tinham saído numa lista
  esquentaram desde então — estão marcadas na lista, com a faixa em que estavam."*

## `AVISOS-FIXOS` — sempre logo depois do resumo

> **Dois avisos antes de usar a lista:**
>
> 1. **"Antigo" não quer dizer "já ligado".** A marca só diz que a pessoa **já saiu numa lista anterior**.
>    Aqui não fica registrado se a ligação foi feita nem como terminou — quem já recebeu ligação continua
>    aparecendo enquanto der sinal.
> 2. **O aviso de HubSpot cobre pouco.** Ele só enxerga os contatos que já estão na nossa cópia do HubSpot,
>    que é pequena. **Pessoa sem aviso pode ter negócio aberto lá** — na dúvida, confira no HubSpot antes
>    de ligar.

- ⛔ **obrigatório:** os dois, inteiros, em toda geração — inclusive quando `antigas` e `hubspot` forem
  zero. É justamente quando não há nenhum aviso de HubSpot na lista que a pessoa conclui, errado, que não
  existe negócio nenhum.

## `PERGUNTA-FORMATO` — depois do resumo e dos avisos

> **Como você quer a lista?**
>
> - **Planilha** — um arquivo CSV, para abrir no Excel.
> - **Painel** — uma página que abre com dois cliques no navegador, sem internet: a lista inteira com
>   filtros, uma aba com os 50 sinais mais recentes e o telefone pronto para copiar.
>
> Os dois ficam na pasta desta sessão e trazem as mesmas {pessoas_na_lista} pessoas, na mesma ordem. Se
> quiser, entrego os dois.

- Não pergunte se o pedido já disse o formato.

## `ENTREGA-CSV` — depois de gravar e conferir a planilha

> Planilha pronta: **`{arquivo}`**, na pasta desta sessão — {pessoas_na_lista} pessoas, uma por linha,
> conferida contra o banco.
>
> - Quem não tem telefone aparece **com o campo em branco**; o número entra sozinho numa lista futura, se
>   for encontrado.
> - Nas colunas de pontos de 14 e 7 dias, **em branco não é zero**: quer dizer que a pessoa não deu sinal
>   naquele período.
> - A coluna **atencao** traz os avisos de cada pessoa (empresa na lista de bloqueio, conversa comercial
>   já registrada, telefone em lista de não-ligar, mercado a confirmar). Ela sinaliza, não tira ninguém da
>   lista.
> - As quatro últimas colunas trazem o **site**, o **LinkedIn**, o **setor** e o **número de funcionários**
>   da empresa (em faixa, como `51 a 200`), para conhecer a empresa antes de ligar; podem vir em branco.
>
> ⚠️ A planilha tem **telefone e e-mail de pessoas**. Entregue direto a quem vai ligar — por anexo ou pasta
> restrita, **nunca por link público**.

- ⛔ **obrigatório:** o parágrafo de dado pessoal.
- Se a conferência foi só pela contagem (sem terminal), troque "conferida contra o banco" por
  "com a contagem conferida".

## `ENTREGA-PAINEL` — depois de montar o painel

> Painel pronto: **`{arquivo}`**, na pasta desta sessão — {pessoas_na_lista} pessoas, conferido contra o
> banco. Abre com dois cliques em qualquer navegador e não depende de internet.
>
> - Aba **Todos**: a lista inteira, da mais quente para a mais fria.
> - Aba **Top 50**: os 50 sinais **mais recentes** — não os 50 com mais pontos.
> - Os filtros (mercado, "só novos ou que subiram de faixa", "só com telefone") valem para as **duas abas**:
>   com "só com telefone" ligado, a Top 50 mostra os mais recentes **entre quem tem telefone**.
> - Nos pontos de 14 e 7 dias, **um traço não é zero**: quer dizer que a pessoa não deu sinal naquele
>   período.
> - Quem não tem telefone aparece como "Sem telefone"; o número entra sozinho numa lista futura, se for
>   encontrado.
> - Abaixo da empresa de cada pessoa, quando houver, estão os links do **site** e do **LinkedIn da empresa**,
>   o **setor** e o **número de funcionários** (em faixa).
> - O painel é só de consulta: é o retrato da lista de {gerado_em} e não muda depois.
>
> ⚠️ O arquivo tem **telefone e e-mail de pessoas**. Entregue direto a quem vai ligar — por anexo ou pasta
> restrita, **nunca por link público**.

- ⛔ **obrigatório:** o parágrafo de dado pessoal.
- Se a lista tem menos de 50 pessoas, a aba Top 50 traz todas, na ordem do sinal: diga assim.
- Se saíram os dois, entregue numa mensagem só: a planilha (`ENTREGA-CSV`, sem repetir o aviso de dado
  pessoal) e depois o painel.

## `PAINEL-NAO-CONFERE`

Quando a conferência não bateu (`confere: False`):

> **Não entreguei o painel.** Montei a página e ela não bateu com o que está no banco — pode haver um dado
> fora do lugar, e num telefone isso significa ligar para a pessoa errada. A planilha está conferida e
> pode ser usada: quer que eu a entregue?

Quando o problema é o modelo da página (`modelo inteiro: False`):

> **Não entreguei o painel.** O modelo da página desta instalação não está como deveria, e eu não monto o
> painel em cima de um modelo alterado. Isso é com quem cuida da instalação do plugin. A planilha está
> conferida e pode ser usada: quer que eu a entregue?

- Nos dois casos a planilha já passou na conferência dela; se não tivesse passado, a mensagem seria
  `ARQUIVO-NAO-CONFERE` e nada seria entregue.

## `PERGUNTA-REGISTRO` — a pergunta final

> **Registro esta lista como entregue?**
>
> Registrar marca essas {pessoas_na_lista} pessoas como "já saíram numa lista": na próxima geração elas
> aparecem como **antigas**, e só quem entrar depois aparece como **nova**.
>
> - **Sim** — se a lista vai mesmo para o comercial.
> - **Não** — se foi só para conferir. Nada é gravado e a próxima lista sai igual a esta.

- ⛔ **obrigatório:** a pergunta vem **sozinha**, depois da entrega, e você espera a resposta. Nunca registre
  junto com a pergunta, nem por ter recebido um "ok" sobre outra coisa.

## `QUEM-OPERA` — depois do "sim", se o nome ainda não foi dito

> Quem está gerando esta lista? O nome fica guardado junto do registro.

- ⛔ **obrigatório:** é uma pergunta literal. Não use o seu nome, o nome da skill, o e-mail da conta nem um
  nome que apareceu em outra parte da conversa. Sem o nome, não há registro.

## `REGISTRO-FEITO`

> Registrado: **{registrados} pessoas** marcadas como entregues em {registrado_em}, por **{nome}**.
> Rótulo desta lista: **{rotulo}** — é por ele que se encontra este registro depois.
>
> Na próxima lista elas aparecem como antigas. Lembrando: isso diz que **saíram numa lista**, não que
> receberam ligação.

- `{registrados}` e `{registrado_em}` são os da chamada que gravou (`receitas-cold-call.md §3`); a data já
  vem no horário de Brasília.

## `FORA-DA-FILA` — junto do `REGISTRO-FEITO`, quando houver

> **{n} pessoas da lista ficaram fora do registro:** saíram da fila entre a geração e agora — o último
> sinal passou dos 30 dias, ou a pessoa respondeu ou pediu para não receber mais. Continuam na lista que
> você tem; só não foram marcadas.

- Só use este bloco depois que a conferência dos identificadores passou (`receitas-cold-call.md §3`).
  Identificador copiado errado não é "pessoa que saiu da fila".

## `PREVIA` — quando a resposta é "não"

> Combinado: **nada foi gravado**. Esta lista vale como prévia — todos continuam como estavam, e a
> próxima lista sai com as mesmas marcas de novo e antigo.

## `COPIA-NO-HISTORICO` — no fim, depois da limpeza, quando a resposta do banco foi salva num arquivo

> Apaguei as cópias de trabalho que eu tinha feito. **Uma cópia da lista inteira continua neste computador**:
> o próprio Claude Code guardou a resposta do banco no histórico desta conversa, em
> `{caminho do arquivo}`. Ela não sai daqui, mas tem telefone e e-mail de todo mundo da lista. Eu não mexo
> nela; se você quiser, pode apagar esse arquivo à mão.

- Uma vez por conversa, no relato da limpeza (depois do `PREVIA` ou do `REGISTRO-FEITO`). Não ofereça
  apagar e não pergunte se pode: a skill não apaga o histórico da sessão (`SKILL.md`, passo 9).
- Só quando a resposta veio salva num arquivo. Lista pequena, que veio inteira na conversa, não tem este bloco.

## `JA-REGISTRADA`

> Esta lista **já estava registrada** com o rótulo **{rotulo}** — não gravei de novo, para não duplicar.

## `SEM-PERMISSAO-DE-ESCRITA`

> A lista está pronta e pode ser usada, mas **não consegui registrar**: a conexão com o banco
> neste computador só permite leitura. **Nada foi gravado** — na próxima geração todos continuam como novos.
>
> Para registrar, peça a quem cuida da instalação do plugin para liberar a gravação. Depois é só gerar a
> lista de novo e registrar.

## `ARQUIVO-NAO-CONFERE`

> **Não entregue esta planilha.** Gravei o arquivo duas vezes e ele não bateu com o que está no banco — pode
> haver um dado copiado errado, e num telefone isso significa ligar para a pessoa errada. Quer que eu tente
> gerar de novo?

- Lista que não foi entregue não tem pergunta de registro, e planilha que não confere não vira painel.

---

## Casos de borda

### `ARGUMENTO-INVALIDO` — o mercado pedido não é Brasil nem EUA

> Não reconheci **"{texto}"** como mercado. A lista sai para **Brasil**, para **EUA** ou para **os dois**.
> Qual você quer?

- Não adivinhe e não gere "todos" por conta própria: uma lista do mercado errado vai para o operador errado.

### `MERCADO-VAZIO` — o mercado pedido não tem ninguém, o outro tem

> **Ninguém do {Brasil / EUA} na lista hoje:** nenhuma pessoa de campanha desse mercado deu sinal real de
> interesse nos últimos 30 dias.
>
> No {outro mercado} há **{n} pessoas**. Quer essa lista?

- Não grave planilha vazia, não monte painel vazio e não faça a pergunta de registro.

### `FILA-VAZIA` — ninguém em nenhum mercado

> **Não há ninguém para ligar hoje:** nenhuma pessoa deu sinal real de interesse nos últimos 30 dias. Isso
> costuma acontecer quando as campanhas ficaram um período sem enviar e-mail.

- Não grave planilha e não faça a pergunta de registro.

### `FILA-INDISPONIVEL` — a leitura deu erro

> **Não consegui ler a fila de ligação** — ela não respondeu nesta conexão ({motivo curto}). Não é algo que
> dê para resolver por aqui: avise quem cuida do motor. Prefiro não te entregar lista nenhuma a entregar uma
> montada por outro caminho, que viria cheia de abertura automática.

- `{motivo curto}` em português: "a fila não existe neste banco", "sem permissão de leitura", "a conexão
  caiu". Nunca cole a mensagem de erro inteira.

---

## Pedidos que esta skill não atende (a saída vem na mesma frase)

- **"Marca que eu já liguei para fulano" / "registra o resultado da ligação."**
  > Ainda não dá para registrar o resultado das ligações por aqui — isso entra numa próxima versão. Hoje a
  > lista só sabe quem **já saiu** numa lista anterior.
- **"Busca o telefone de quem está sem."**
  > A busca de telefone roda à parte, sozinha; eu não disparo daqui. Quem estiver sem número hoje aparece
  > com telefone numa lista futura, se a busca encontrar.
- **"Publica o painel" / "abre numa página no Claude" / "sobe num link para eu mandar."**
  > O painel não é publicado em lugar nenhum: ele é um arquivo, como a planilha, e abre com dois cliques
  > no navegador de quem receber. A lista tem telefone e e-mail de pessoas, então o caminho é mandar o
  > arquivo direto a quem vai ligar — por anexo ou por uma pasta restrita, nunca por link público.
- **"Põe um botão para marcar quem eu já liguei" / "exporta do painel."**
  > O painel é só de consulta: não guarda nada e não exporta. Registrar o resultado das ligações entra
  > numa próxima versão. Para anotar ao lado de cada pessoa, o caminho hoje é a planilha.
- **"Muda a cor" / "tira essa coluna do painel" / "acrescenta uma aba."**
  > O painel sai sempre no mesmo modelo, que eu só preencho. Mudança no modelo é com quem cuida do plugin.
- **"Só os 20 primeiros" / "só quem é para ligar."**
  > A lista sai sempre inteira, já em ordem: os primeiros são os mais quentes. Na planilha, é só filtrar a
  > coluna **faixa**; no painel, a aba Top 50 e os filtros fazem o recorte.
- **"Só os da campanha X."**
  > A lista junta todas as campanhas do mercado e não separa por campanha. Para ver quem abriu ou clicou
  > numa campanha específica, o caminho é o `/campanha-status`.
- **"Desfaz o registro" / "registrei sem querer."**
  > Não desfaço registro por aqui. Passe o rótulo **{rotulo}** para quem cuida do motor: é por ele que o
  > registro é encontrado e removido.
- **"Tira essa pessoa da lista" / "essa empresa é cliente."**
  > Não tiro ninguém da lista. Se a empresa não deve ser prospectada, o caminho é o `/bloqueio` — a partir
  > daí as pessoas dela passam a sair marcadas na coluna de atenção.
