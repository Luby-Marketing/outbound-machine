---
description: Rotina de engajamento no LinkedIn — curtir/reagir nas publicações dos leads (criar · status · editar · parar).
argument-hint: "[nome da rotina ou da campanha, opcional]"
---

Invoque a skill **engajamento** (plugin `outbound-campaigns`) para criar e operar uma rotina de engajamento no
LinkedIn — reagir às publicações do próprio lead para aquecê-lo antes ou durante a abordagem. Fluxo de criação:
**quem recebe** (campanha existente ou planilha CSV) → **de quais perfis sai** → **reação, duração e ritmo** →
rotina criada **parada** → **simular a carga** (quem entra, quem fica de fora e por quê) → **resumo de
segurança** → **"sim" explícito** → no ar. Também: status, editar em andamento e parar.

⚠️ **A reação é pública e permanente** — não existe desfazer por integração. O resumo de confirmação tem de
dizer isso, parar tem de informar quantas reações permanecem no ar, e um pedido de desfazer é respondido com a
**lista de publicações para remoção manual**, nunca com uma promessa de reversão.

Rotina / campanha / contexto (se houver): $ARGUMENTS
