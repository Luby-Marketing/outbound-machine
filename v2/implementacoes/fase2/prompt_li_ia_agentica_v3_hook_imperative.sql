-- ═══════════════════════════════════════════════════════════════════════════
-- prompt_li_ia_agentica_v3_hook_imperative  (nearsmart pbvjsixlqnuzcnqahbxu)
-- ---------------------------------------------------------------------------
-- Campanha "IA Agêntica - Mão de Obra Infinita - BR" (84d37f54-80fc-44bf-a233-2c6193e5fad8),
-- copy `li-ia-agentica-ai-v3` (LinkedIn, mode ai, gpt-4o-mini, temp 0.5).
--
-- PROBLEMA: o tratamento off-topic enxertado no passo 3 (hierarquia a/b/c) DILUIU o
-- "fecho-no-gancho" dos on-topic — o modelo fechava numa pergunta genérica de cargo
-- ("Como CTO da X, ...") copiando o EXEMPLO do ramo (b), mesmo quando havia post on-topic.
-- Confirmado por harness isolado (gen-li-copy, li_outbox descartável provider_id NULL,
-- insights do cache ob_profile_insights, SEM enviar) nos perfis Rodrigo/Wagner/Maise:
-- ANTES → os 3 fechavam com pergunta genérica de cargo (gancho caído).
--
-- FIX: torna o ramo (a) IMPERATIVO — post on-topic ⇒ OBRIGATÓRIO fechar CITANDO o post
-- de forma específica (aponta os campos `hooks`/`recent_activity_summary` do
-- {profile_insights}); âncora-no-cargo/empresa vira FALLBACK só de off-topic / insights vazio.
-- Reforço no checklist final. Só o passo 3 + a linha do checklist mudam (resto byte-a-byte).
--
-- DEPOIS (harness, mesmos 3 perfis): os 3 fecham citando o post real
-- (Rodrigo→refatoração de agentes de código; Wagner→fintech_devcon + agnosticidade de agentes;
--  Maise→post sobre clareza de conhecimento do time). Sem travessão, dentro do limite, JSON puro.
--
-- Técnica segura: SELECT do prompt ao vivo + replace() ancorado byte-a-byte (aborta se a
-- âncora não bater). Idempotente na prática — re-rodar só re-aplica se o texto antigo existir.
-- ═══════════════════════════════════════════════════════════════════════════
DO $mig$
DECLARE
  v text;
  old3 text := $o3$3. FECHO. Escolha a PONTE para a pergunta nesta ordem:
   a) o post/tema recente da pessoa (do {profile_insights}), SÓ se tiver relação com o mundo da oferta (tecnologia, engenharia, IA, dados, produto, operação, eficiência, escalar time, negócio). Este é o melhor caso.
   b) se o post recente for OFF-TOPIC (pessoal, hobby, esporte, viagem, política, felicitações), IGNORE o post: NÃO o mencione nem tente ligá-lo à oferta. Ancore no CARGO/EMPRESA e num desafio típico da função (ex.: "como CTO da X, manter o time de engenharia no ritmo do roadmap").
   c) se não houver nada útil, feche com uma pergunta consultiva neutra.
   Feche com UMA pergunta leve de baixo atrito. Se ficar natural, nomeie a empresa dela. NUNCA invente gancho, NUNCA force um post off-topic, NUNCA use localização ou nº de seguidores.$o3$;
  new3 text := $n3$3. FECHO. Termine com UMA pergunta leve de baixo atrito. A PONTE dessa pergunta é decidida NESTA ORDEM:
   a) CASO PADRÃO (é o melhor e o esperado): se o {profile_insights} traz um post/tema recente com QUALQUER relação com o mundo da oferta (tecnologia, engenharia, IA, dados, produto, operação, eficiência, escalar time, negócio), você é OBRIGADO a fechar CITANDO esse post/tema de forma ESPECÍFICA — mostre que leu, referenciando o assunto concreto (o tema, o evento ou a afirmação do post; use os campos hooks e recent_activity_summary do {profile_insights}). É ERRADO fechar com uma pergunta genérica de cargo quando existe um gancho on-topic. Modele assim, adaptando ao caso (não copie a frase): "vi seu post sobre <assunto concreto do post>, como você tem lidado com <a questão que ele levanta>?".
   b) FALLBACK — SÓ se o post recente for OFF-TOPIC (pessoal, hobby, esporte, viagem, política, felicitações) OU o {profile_insights} vier vazio / sem gancho útil: aí sim ignore o post e ancore no CARGO/EMPRESA e num desafio típico da função (ex.: "como CTO da X, manter o time de engenharia no ritmo do roadmap").
   c) se não houver NADA útil, feche com uma pergunta consultiva neutra.
   Se ficar natural, nomeie a empresa dela. NUNCA invente gancho, NUNCA force um post off-topic, NUNCA use localização ou nº de seguidores.$n3$;
  oldc text := $oc$ANTES DE RESPONDER, confirme: abre com nome + credibilidade · oferta leve e no tom (não colada, não em lista) · fecha no gancho ON-TOPIC (se off-topic, IGNORA e ancora no cargo, sem mencionar o post) · mensagem COMPLETA dentro do limite (não cortada) · sem jargão · sem travessão · JSON puro.$oc$;
  newc text := $nc$ANTES DE RESPONDER, confirme: abre com nome + credibilidade · oferta leve e no tom (não colada, não em lista) · FECHO: se há gancho on-topic no {profile_insights}, a pergunta final CITA o post/tema específico (NÃO uma pergunta genérica de cargo); cargo/empresa só quando o post é off-topic ou não há gancho · mensagem COMPLETA dentro do limite (não cortada) · sem jargão · sem travessão · JSON puro.$nc$;
BEGIN
  SELECT prompt INTO v FROM prompts WHERE id='li-ia-agentica-ai-v3';
  IF v IS NULL THEN RAISE EXCEPTION 'prompt nao encontrado'; END IF;
  IF position(old3 in v)=0 THEN RAISE EXCEPTION 'ancora step3 nao bateu (byte-a-byte)'; END IF;
  IF position(oldc in v)=0 THEN RAISE EXCEPTION 'ancora checklist nao bateu (byte-a-byte)'; END IF;
  v := replace(v, old3, new3);
  v := replace(v, oldc, newc);
  IF position('OBRIGADO a fechar CITANDO' in v)=0 THEN RAISE EXCEPTION 'novo texto ausente pos-replace'; END IF;
  UPDATE prompts SET prompt=v, updated_at=now() WHERE id='li-ia-agentica-ai-v3';
  RAISE NOTICE 'ok: prompt li-ia-agentica-ai-v3 atualizado, novo tamanho=%', length(v);
END $mig$;
