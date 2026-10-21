# Documento de Requisitos do Produto (PRD)
## Gerar campanha a partir das conexões de 1º grau (`/gerar-campanha-conexoes`)

> **Numeração própria, RF-01 em diante** — independente da rotina de engajamento (que já usa RF-01…RF-45).
>
> **Decisões fechadas com a Karime em 2026-10-13.** As que mais restringem o desenho: extração sem a sessão da
> conta (RF-06), comentários fora por indisponibilidade (RF-08), varredura completa (RF-07) e uma oferta por
> rodada (RF-04).

## Visão Geral

A Máquina hoje prospecta **listas frias**: alguém traz um CSV, o motor enriquece, escreve e dispara. A **rede
de 1º grau** de cada pessoa da Luby — gente que já aceitou o convite e já conhece o nome — está fora disso, e
trabalhá-la à mão não escala: abrir conexão por conexão, decidir quem serve para qual oferta e escrever
mensagem individual é trabalho de dias numa rede de mil pessoas.

Esta feature é um comando, **`/gerar-campanha-conexoes`**, que conduz o caminho inteiro em pt-BR: lê a rede de
1º grau de uma conta conectada, enriquece pessoa e empresa, pontua cada conexão contra **uma oferta**, entrega
uma planilha para o usuário revisar, escreve o copy individual **na voz dele**, devolve a planilha para ele ler
tudo e, só então, cria a campanha e dispara pelo LinkedIn no formato que já usamos. São **duas etapas com uma
revisão humana cada** — *quem serve* e *o que vai ser dito* — e nada é enviado sem passar pelas duas.

O que torna isso viável sem pôr conta em risco: **listar não gera visita**, e a **leitura dos perfis não usa a
sessão de ninguém** — não notifica, não conta visualização e não consome os tetos das contas que sustentam o
outbound ao vivo.

## Objetivos

Sucesso é a rede pessoal virar pipeline sem queimar relação nem expor conta. Metas iniciais, a calibrar no
piloto:

- **≥ 20% de resposta à primeira mensagem** — a rede é morna, não fria; abaixo disso, a seleção ou a voz erraram.
- **0 visitas de perfil** geradas pela análise e **0 contas restringidas** pela feature.
- **≥ 60% das linhas aprovadas sem ajuste**: nota pouco confiável transforma revisão em retrabalho.
- **100% das mensagens com o texto exatamente como aprovado** pelo usuário.
- **100% de rastreabilidade**: por pessoa, nota, justificativa, oferta, idioma e texto enviado; por descarte, o motivo.
- **0 mensagens** para quem pediu para não ser contatado.
- **Menos de um dia útil** entre "quero rodar" e campanha pausada pronta, numa rede de até 2.000 conexões.
- **Custo abaixo de US$ 15** por rodada de 1.500 conexões.

**Meta de negócio:** um canal que não depende de comprar lista, reaproveitando a rede para várias ofertas.

## Histórias de Usuário

**Primária: o dono da rede** (sócio, líder comercial ou Talent Specialist) — não-técnico, e é ele quem
**assina** as mensagens. **Secundárias:** o **operador de growth**, que pode conduzir a rodada para outra
pessoa, e o **líder de growth**, que precisa saber o que foi dito em nome de quem.

- Como **dono da rede**, quero saber **quem da minha rede serve para uma oferta** sem abrir 1.500 perfis.
- Como **dono da rede**, quero **ler e ajustar a lista** antes de qualquer mensagem sair no meu nome.
- Como **dono da rede**, quero que a mensagem **pareça escrita por mim**.
- Como **dono da rede**, quero **ler todos os textos** antes do disparo e reescrever o que eu quiser.
- Como **dono da rede**, quero saber **quem já está sendo abordado** por outra campanha da Luby.
- Como **operador**, quero rodar a **mesma rede com outra oferta**, sem enriquecer nem pagar de novo.
- Como **líder**, quero ver essa campanha no status **junto das outras**.

**Casos de borda:** conexão sem empresa, empresa sem página, perfil que a extração não encontra, conexão da
própria Luby, cliente ativo, empresa bloqueada, conexão já em campanha, oferta sem ninguém aderente, copy
reescrito fora das regras, rodada interrompida na varredura.

## Principais funcionalidades

### 1. Uma rodada, um comando

**RF-01** — `/gerar-campanha-conexoes` conduz a rodada em pt-BR, em fases com **parada obrigatória**: conta e
oferta → ler e enriquecer a rede → **planilha de aderência (revisão 1)** → cartão de voz → copy individual →
**planilha de copy (revisão 2)** → campanha pausada → resumo → "sim" → ativar.

**RF-02** — A rodada roda sobre **uma conta já conectada ao motor**, e o **remetente é obrigatoriamente o dono
da rede** — são as conexões dele.

**RF-03** — A rodada é **retomável**: o estado vive fora da conversa, então o usuário pode sair, voltar e
continuar de onde parou, inclusive no meio da varredura.

**RF-04** — Uma rodada cruza **uma oferta** com a rede, escolhida pelo usuário no catálogo. A primeira é
**refatoração de legado**.

### 2. Ler a rede sem gastar a conta

**RF-05** — A lista de conexões de 1º grau vem da **sessão conectada da própria conta** — único caminho, por ser
dado privado — e **listar não gera visita de perfil**.

**RF-06** — O enriquecimento **não usa a sessão de ninguém**: nenhuma visita, nenhuma notificação, nenhum
consumo dos tetos da conta. É essa condição que permite varrer a rede inteira.

**RF-07** — A rede é varrida **inteira**, sem amostragem: cada conexão recebe **perfil** (cargo, histórico de
experiência, formação, competências, localidade) e a **página da empresa** (indústria, porte, sede).

**RF-08** — **Comentários feitos pela pessoa estão fora**: nenhuma fonte disponível os entrega — é
indisponibilidade, não preferência.

**RF-09** — Os **posts das conexões não são lidos** em nenhuma fase.

**RF-10** — Conexão não encontrada ou sem dado suficiente **não é erro**: fica registrada com o motivo e sai
da rodada.

**RF-11** — O enriquecimento é **guardado sem prazo** e **reusado** na próxima oferta sobre a mesma rede.

### 3. Pontuar contra a oferta

**RF-12** — Cada conexão recebe **nota de aderência à oferta** e **justificativa de uma frase**, legível por
leigo, que só afirma **o que o enriquecimento mostrou**.

**RF-13** — As ofertas vivem num **catálogo no banco**: o que resolve, para quem, sinais de aderência,
contraindicações.

**RF-14** — O catálogo é **mantido pelo próprio usuário, pela conversa** — cadastrar, editar e desativar oferta
sem SQL e sem mexer em código. Oferta sem os campos obrigatórios não entra, e **editar oferta não altera rodada
já aprovada nem campanha no ar**: vale da próxima rodada em diante.

**RF-15** — O sistema **sugere o corte**; a planilha traz **só quem passou**, ordenada por nota. Os de fora
viram **contagem por motivo**, com a lista completa disponível a pedido.

**RF-16** — Valem as **supressões do motor** antes da planilha: opt-out, descadastro, não-contatar, bounce, a
própria Luby e **empresa bloqueada**, com as razões do `/bloqueio`.
> *Decidido na tarefa 4.0 (14/10): a própria Luby entrou no `block_company` (vale para todo o motor); o domínio do
> site da empresa também bloqueia; **bounce de e-mail não corta** (não diz nada do LinkedIn). Ver CX-42…CX-48 em
> `../../README.md`.*

**RF-17** — Conexão **já matriculada em outra campanha** não é removida: é **marcada na planilha** com a
campanha e o estado, e a decisão é do usuário, linha por linha.

### 4. As duas planilhas

**RF-18** — A **revisão 1** é uma planilha para abrir no Excel, uma linha por pessoa: nome, cargo, empresa,
indústria e porte, oferta, nota, justificativa, idioma, marca de campanha em andamento e link do perfil.
> *Decidido na tarefa 5.0 (15/10, decisão 5.1-c): a dona **abre o arquivo no Google Sheets**, não no Excel. O
> arquivo continua sendo um CSV baixado e devolvido (sem integração com o Google — o "Fora do escopo" abaixo segue
> valendo): separador **vírgula**, UTF-8 com BOM, e a volta aceita também o que o Excel pt-BR salva (`;`,
> windows-1252). A cópia aberta no Drive é dela e fica fora da purga do Storage. Ver CX-50 e CX-55 em
> `../../README.md`.*

**RF-19** — O usuário **ajusta no próprio arquivo** e devolve; **tirar a linha é tirar a pessoa**. Os ajustes
voltam **lidos pelo servidor**, não colados na conversa.

**RF-20** — A **revisão 2** é a mesma planilha com a coluna de **copy** — uma mensagem por pessoa e por toque da
cadência. O usuário pode reescrever qualquer texto.

**RF-21** — **O texto aprovado é o texto que sai.** Nada reescreve, reformata, traduz ou regenera o copy no
disparo.

**RF-22** — Nenhuma fase avança sem **"sim" explícito** depois de cada planilha.

### 5. O copy na voz do dono

**RF-23** — O copy sai **na voz do dono da rede**, de um **cartão de voz** construído dos **posts da própria
conta dele** e de exemplos que ele cola, **aprovado uma vez** e reusado nas rodadas seguintes.

**RF-24** — O copy é **individual** — cargo, empresa e o encaixe com a oferta — e **não usa os posts da
conexão** (RF-09).

**RF-25** — Regras do texto, sem exceção: trata a pessoa como **conexão existente**, nunca como estranho; **não
afirma nada que o enriquecimento não mostre**; sem folheto de serviços, sem emoji, sem hashtag; dentro do limite
de caracteres da mensagem do LinkedIn.

**RF-26** — O **idioma é perguntado por rodada** (pt-BR ou en-US) e vale para a rodada inteira; quem não encaixa
fica para outra. Idioma nunca é implícito — o padrão do motor é inglês fixo.

### 6. Criar e disparar

**RF-27** — A **cadência é montada na hora pelo usuário** (quantos toques, qual intervalo), como em
`/campanha-nova`. Conexão de 1º grau **já está aceita**: não há convite, o toque é **mensagem**.

**RF-28** — A campanha nasce **pausada**, com o remetente fixado, e só é ativada após o resumo e um "sim".

**RF-29** — O **ritmo diário usa o teto da conta** já configurado, e a campanha respeita a **janela comercial do
mercado da conta** e o **parar ao responder**, como os demais toques de LinkedIn.

**RF-30** — O **resumo de confirmação** mostra: conta e remetente, oferta, quantas pessoas, idioma, cadência,
teto diário, em quanto tempo a lista esgota, quantos foram suprimidos e por quê, e quantos estão em outra
campanha.

**RF-31** — A campanha aparece em `/campanha-status` como qualquer outra.

**RF-32** — Rodar a **mesma rede com outra oferta** reusa o enriquecimento e cria **outra campanha**; nunca
altera a que está no ar, e a mesma pessoa não entra duas vezes na mesma oferta.

### 7. Entrada em produção

**RF-33** — **Antes de construir**, provar na instância real, com chamada de verdade: (a) listar as conexões de
1º grau pela conta conectada e **quais campos a lista devolve**; (b) enriquecer perfil e empresa **sem sessão**.
Premissa não provada não vira código.

**RF-34** — A primeira rodada é um **piloto**: uma conta, a oferta de refatoração de legado, campanha pausada,
as duas revisões e "sim" explícito.

## Experiência do usuário

**Superfície:** plugin `outbound-campaigns`, comando novo `/gerar-campanha-conexoes`, em pt-BR, para usuário
não-técnico. Regra de ouro: **esconder a máquina, nunca esconder uma decisão de negócio**.

**Decisões sempre explícitas**, cada uma com padrão sugerido: conta e remetente, oferta, idioma, corte de
aderência, cadência, teto diário e o que fazer com quem já está em campanha. Fica escondido: como a lista é
lida, onde o dado é guardado, como a nota é calculada. Antes de varrer, o comando diz **quanto tempo leva e
quanto vai custar**. **Cadastrar oferta é conversa** (RF-14), não formulário nem SQL.

**Parar:** pausar interrompe **só o que não saiu**; mensagem enviada **não volta**, e a interface diz isso em
vez de deixar o usuário supor que há desfazer.

**Acessibilidade:** saída **textual e estruturada**, sem depender de cor; planilha ordenada por nota, com
cabeçalho legível; estados rotulados; erro com o que fazer a seguir; zero jargão.

## Restrições técnicas de alto nível

- **Integrações obrigatórias:** **Supabase (nearsmart)** e o **motor `ob_*`** (campanha, remetentes, cadência,
  matrículas, supressões, janela, status); **Unipile** para a lista e os posts da própria conta; um **provedor
  de extração sem sessão** para perfil e empresa; o plugin `outbound-campaigns`.
- **Divisão de responsabilidade não negociável:** a **lista** só pela sessão conectada; a **leitura de perfil
  nunca** pela sessão. **Nenhum cookie de conta real em ferramenta de terceiro.**
- **Premissas a provar antes de construir** (RF-33): documentação de provedor descreve o produto dele, não a
  nossa instância.
- **Contas compartilhadas com o outbound ao vivo:** a feature não pode acelerar o envio nem consumir tetos das
  contas além do que qualquer campanha nova consome.
- **Idioma explícito obrigatório** (RF-26): sem ele, o motor cai em inglês fixo.
- **Custo variável por rodada** (~US$ 4 por mil perfis e por mil empresas), em redes de até ~5.000 conexões:
  exige **projeção antes** e **teto de gasto**.
- **LGPD:** a rede inteira é enriquecida por um terceiro, incluindo quem nunca será contatado. Guardar o mínimo
  necessário à decisão; pedido de não contatar vale nas rodadas seguintes.
- **Mensagem enviada no LinkedIn não é editável nem apagável** — o texto aprovado é definitivo.

*Detalhes de implementação ficam para a Especificação Técnica.*

## Fora do escopo

- **Comentários feitos pelas conexões** (indisponíveis em qualquer fonte) e **posts das conexões**.
- **Conectar conta nova** na Unipile.
- **Mais de uma oferta na mesma rodada** e casamento automático de "melhor oferta".
- **Conexões de 2º e 3º grau**, convite, canal de e-mail e os passos de visita, curtida e comentário.
- **Aprovação mensagem a mensagem no disparo** — a revisão 2 é a aprovação.
- **Responder as respostas**, qualificar interessado e escrever em CRM.
- **Planilha em Google Sheets** e qualquer interface web. *(Integração com o Google; abrir o CSV no Google Sheets é
  como a dona usa a planilha — RF-18.)*
- **Medição formal de *uplift*** e teste A/B de copy.
- **Alterar campanha que já está no ar.**

*(Nota: riscos técnicos de implementação serão detalhados na Especificação Técnica.)*
