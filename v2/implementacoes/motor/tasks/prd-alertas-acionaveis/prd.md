# Documento de Requisitos do Produto (PRD)

> Feature: **alertas acionáveis** — revisão das notificações de observabilidade do motor `ob_*`.
> Origem: revisão de 05/11/2026 e decisões da Karime no mesmo dia. Diagnóstico com números e consultas em
> `contexto-e-decisoes.md`, nesta pasta.

## Visão Geral

O motor de outbound avisa no Discord quando algo dá errado: bounce alto, campanha sem envio, remetente parado,
telefone do cold call que não chegou. Hoje o canal recebe cerca de 21 mensagens por dia, e quase todas repetem
o que já se sabe ou descrevem algo que não é problema:

- o vigia de bounce repete a cada 12 horas, para sempre, a taxa da vida inteira de campanhas que nem enviam mais
  (77% dos avisos dos últimos 30 dias);
- "campanha sem envio" abre todo sábado e "recupera" toda segunda;
- "fila vencida sem envio" abre no fim de semana e quando a janela abre, e "recupera" quando a janela fecha;
- todo "🟢 Recuperado" parece boa notícia, mesmo quando só a janela fechou ou o prazo venceu.

Enquanto isso, os riscos reais passam em silêncio:

- **a taxa de bounce da conta inteira do Resend chegou a 4,03% na semana de 19/10.** Acima de 4%, o Resend pode
  pausar todos os envios de e-mail da Luby, e nada avisou;
- a trava de bounce pausou campanhas 8 vezes sem avisar ninguém;
- três quartos dos bounces são de domínio morto ou de bloqueio do destinatário, e a regra atual mistura tudo.
  Endereços de domínio morto voltam a cada campanha nova (107 endereços já deram bounce em duas ou mais);
- alertas abertos há semanas somem da vista, porque cada um avisa uma única vez.

Esta feature transforma o canal em uma lista curta do que pede ação. É para quem opera as campanhas (marketing)
e para quem cuida do motor.

## Objetivos

- **Volume:** média de no máximo 4 mensagens por dia útil no canal, medida nas duas semanas após a entrada em
  produção. Antes do go-live, uma reprodução das regras novas sobre os 30 dias anteriores deve dar no máximo
  esse número.
- **Nenhum risco de conta sem aviso:** reproduzindo outubro, a semana de 19/10 tem de gerar aviso antes de a taxa
  da conta passar de 4%.
- **Nenhum falso "Recuperado":** 100% dos fechamentos dizem o motivo; nenhum diz "resolvido" quando a janela só
  fechou, a campanha foi pausada ou o prazo venceu.
- **Nada esquecido:** todo alerta aberto há mais de 3 dias aparece no resumo diário.
- **Fim dos falsos positivos de calendário:** na reprodução dos 30 dias, zero alertas de campanha parada em dia
  ou horário em que o motor não envia.
- **Lista mais limpa:** zero envios para domínio já suprimido como morto.
- **Detector saudável:** o próprio pipeline de alertas responde com sucesso em pelo menos 99% das rodadas
  (era 13% a 79% por dia antes da correção de 05/11).

## Histórias de Usuário

- Como **operadora das campanhas**, quero saber quando o bounce da conta inteira se aproxima do limite do Resend,
  para agir antes que todos os envios de e-mail parem.
- Como **operadora**, quero ver separados "lista ruim" (endereço inexistente ou domínio morto) e "estão nos
  bloqueando" (filtro ou política do destinatário), porque a ação é diferente: limpar a lista ou rever
  reputação e conteúdo.
- Como **operadora**, quero que um aviso de bounce apareça uma vez, escale se piorar e feche sozinho quando
  melhorar, em vez de repetir duas vezes por dia.
- Como **operadora**, quero que "campanha parada" só apareça quando um envio deveria ter saído e não saiu, e
  nunca no sábado, de madrugada ou quando a cadência está só esperando.
- Como **operadora**, quero que cada "🟢 Recuperado" diga o motivo, para eu não comemorar uma janela que fechou.
- Como **responsável pelo motor**, quero um resumo diário dos alertas abertos há mais de 3 dias, para nada ficar
  esquecido como a fila do Daniel (55 dias).
- Como **responsável pelo motor**, quero saber se as respostas de e-mail pararam de chegar, porque é o único
  sinal de que a recepção quebrou.
- Como **responsável pela marca**, quero saber de cada reclamação de spam, porque o Google tolera no máximo 0,3%.
- **Caso de borda:** campanha reativada depois de pausada não pode abrir "parada" no minuto seguinte só porque a
  fila envelheceu enquanto ela estava pausada.
- **Caso de borda:** um problema temporário no servidor de um provedor grande (Gmail, Outlook) nunca pode
  suprimir o domínio inteiro.

## Principais funcionalidades

### F1. Bounce da conta inteira

O limite do Resend vale para a conta, não para a campanha. É o risco mais caro: para tudo de uma vez.

- **RF-01** Medir a taxa de bounce da conta inteira nos últimos 7 dias, com todos os envios da conta.
- **RF-02** Abrir aviso amarelo acima de 3% e vermelho acima de 3,5%. Recuperar quando voltar abaixo, dizendo o
  motivo.
- **RF-03** O aviso mostra a taxa, o limite do Resend (4%) e as campanhas que mais contribuem.
- **RF-04** Nunca pausar nada automaticamente (decisão de 05/11).

### F2. Bounce por campanha, por categoria

Substitui o vigia atual.

- **RF-05** Classificar cada bounce em: **inválido** (endereço inexistente ou domínio morto/inalcançável),
  **bloqueio do destinatário** (filtro, política, conteúdo recusado) ou **outro** (caixa cheia, não identificado).
- **RF-06** Medir por campanha nos últimos 7 dias, só em campanha com pelo menos 200 envios na janela.
- **RF-07** Inválido: amarelo a partir de 2%, vermelho a partir de 3%. Bloqueio: amarelo a partir de 1%, vermelho
  a partir de 2%. São avisos separados.
- **RF-08** Cada aviso abre uma vez, gera nova mensagem só ao passar de amarelo para vermelho e recupera quando a
  taxa volta abaixo do limite ou a campanha deixa de ter envios suficientes na janela, dizendo qual dos dois.
- **RF-09** O aviso mostra taxa, contagem e as caixas de envio que mais contribuem.

### F3. Sem pausa automática por bounce

- **RF-10** Nenhuma campanha é pausada automaticamente por bounce. As travas atuais deixam de existir. O aviso
  vermelho é o pedido de decisão (decisão de 05/11).

### F4. Supressão de domínio morto

- **RF-11** Quando o Resend desiste de entregar porque o domínio não existe ou o servidor não responde, o domínio
  inteiro deixa de receber, em qualquer campanha, já na primeira ocorrência.
- **RF-12** Vale também para matrículas em andamento: o próximo e-mail para aquele domínio não sai.
- **RF-13** Nunca suprimir o domínio inteiro de um provedor público de e-mail, nem de um domínio que teve entrega
  confirmada nos últimos 30 dias. Nesses casos, suprime só o endereço.
- **RF-14** Cada supressão guarda o motivo, a data e o bounce que a causou, e pode ser desfeita.
- **RF-15** Uma carga inicial com os domínios mortos já observados é mostrada para revisão antes de aplicar.

### F5. Campanha parada, sem falso positivo de calendário

- **RF-16** Os alertas de campanha parada contam o tempo só dentro da janela da campanha **e** nos dias e horas
  em que o motor de fato envia. As campanhas de 7 dias continuam como estão (decisão de 05/11), então o alerta
  precisa saber que o motor não envia no fim de semana.
- **RF-17** "Sem envio" só abre quando existe um envio que deveria ter saído e não saiu, inclusive quando o
  motor reagenda o mesmo passo sem parar. Não abre para cadência que só espera um prazo ou o fim.
- **RF-18** "Fila vencida sem envio" só abre depois de a janela estar aberta há pelo menos 3 horas naquele dia.
  Quando a janela fecha, o alerta continua aberto, sem "recuperado", até a próxima janela mostrar se voltou.
- **RF-19** Reativar uma campanha pausada reinicia a contagem: nada abre nas 3 primeiras horas após a reativação.
- **RF-20** "Remetente inativo com fila" ignora matrícula de campanha pausada, arquivada ou encerrada, e o aviso
  nomeia as campanhas afetadas.

### F6. Recuperação com motivo

- **RF-21** Todo fechamento de alerta diz o motivo e separa dois casos:
  - **Resolvido**, quando o problema sumiu: voltou a enviar, taxa abaixo do limite, remetente reativado,
    respostas voltaram;
  - **Encerrado**, quando o alerta perdeu o objeto sem o problema ter sido resolvido: campanha pausada,
    arquivada ou encerrada, cadência terminou, envios insuficientes na janela.
- **RF-22** Quando a condição some por prazo vencido, sem solução (ex.: telefone do cold call que nunca chegou), a
  mensagem diz "encerrado sem solução", nunca "resolvido".

### F7. Resumo diário

- **RF-23** Nos dias úteis, às 9h de Brasília, uma mensagem com os alertas abertos há mais de 3 dias: o que é, há
  quanto tempo e o detalhe atual. Não sai nada se não houver nenhum.
- **RF-24** O resumo inclui todos os tipos de alerta deste canal.

### F8. Sonda de respostas de e-mail

- **RF-25** Em dia útil, abrir aviso vermelho quando nenhuma resposta de e-mail chega por um período em que, pelo
  volume enviado, seria muito improvável não haver nenhuma. Meta: no máximo um alarme falso por mês na reprodução
  dos últimos 60 dias.
- **RF-26** Substitui as sondas do warm-up (inbound mudo e Resend com falha), que estão mortas desde 28/09 e saem
  do detector.

### F9. Reclamação de spam

- **RF-27** Cada reclamação de spam recebida gera um aviso vermelho com a campanha, a caixa de envio e a taxa de
  reclamação da conta em 7 dias. A pessoa já é suprimida hoje; isso continua igual.

### F10. Um canal, uma linguagem

- **RF-28** Todos os avisos desta feature saem no canal do motor, que é o mesmo canal do vigia de bounce
  (confirmado em 05/11), com o mesmo modelo de abrir, escalar e recuperar.
- **RF-29** Duas severidades apenas, com o mesmo nome em todo lugar: **atenção** (amarelo) e **ação** (vermelho).
- **RF-30** Nenhum alerta repete a mesma mensagem a cada rodada.
- **RF-31** Os agendamentos que perdem a função com esta feature são desligados: as 4 travas, o vigia antigo e o
  alerta de saúde do warm-up. Os registros abertos que pertenciam a eles são encerrados.

## Experiência do usuário

- **Quem lê:** a operadora de marketing (não técnica) e quem cuida do motor. Mensagens em pt-BR, sem jargão.
  Nenhuma menciona tabela, função ou código.
- **Formato de cada aviso:**
  - título com o que aconteceu e onde (campanha, caixa ou conta);
  - uma linha com o número e o limite ("inválido 3,2% em 7 dias — limite 3%");
  - uma linha com o que fazer.
- **Fechamento:** a mensagem diz o motivo na primeira linha e se foi resolvido ou só encerrado.
- **Resumo diário:** uma lista curta, do mais antigo ao mais novo, com a idade de cada alerta em dias.
- **Acessibilidade:** a severidade nunca depende só da cor. Cada mensagem traz ícone e palavra: 🟡 Atenção,
  🔴 Ação, 🟢 Resolvido, ⚪ Encerrado. Os números vêm por extenso no texto, não só em gráfico ou cor.
- **Privacidade:** nenhuma mensagem traz e-mail ou nome de lead. Domínio de empresa e nome de campanha podem
  aparecer. **Regra (decisão da Karime, 06/11):** e-mail de lead nunca aparece; caixa de envio da Luby (o endereço
  completo, como nos avisos de bounce) e nome de campanha podem aparecer.

## Restrições técnicas de alto nível

- Tudo vive no projeto Supabase `nearsmart` (`pbvjsixlqnuzcnqahbxu`), sem serviço novo fora dele. A fonte dos
  bounces e das reclamações são os eventos que o Resend já entrega ao motor.
- O detector de alertas tem 30 s por rodada desde 05/11 e já leva ~8 s no horário de pico. O que esta feature
  acrescentar não pode empurrá-lo de volta ao limite.
- O envio de e-mail e o webhook do Resend estão em produção contra prospects reais. Mudanças no caminho de envio
  seguem o padrão do repo: ensaio sem gravar antes, conferência do código vivo antes de trocar, e reversão
  documentada.
- LGPD: endereços de lead não saem para o Discord; supressões guardam a origem para poderem ser revistas e
  desfeitas.
- O limite de bounce do Resend (4% da conta) e o de reclamação do Google (0,3%) são referências externas que esta
  feature acompanha, não controla.

## Fora do escopo

- Pausar campanha automaticamente por qualquer motivo (decisão de 05/11).
- Mudar os dias de envio das campanhas de 7 dias (decisão de 05/11).
- Os alertas dos passos e rotinas de engajamento no LinkedIn: hoje não há campanha nem rotina ativa para medir.
- Avisar falha de envio individual (continua registrada sem aviso, por decisão anterior) e substituir a sonda de
  "Resend com falha".
- Painel ou tela de alertas; o Discord continua sendo a interface.
- Mudar ritmo, limites diários ou distribuição de envio das caixas.
- Validar endereços antes de carregar a lista (verificação prévia de e-mail).
