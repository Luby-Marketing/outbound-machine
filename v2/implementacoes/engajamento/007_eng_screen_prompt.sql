-- =============================================================================
-- 007_eng_screen_prompt.sql — Tarefa 4.0: prompt de triagem da ob-eng-scan-posts
-- Projeto: nearsmart (pbvjsixlqnuzcnqahbxu)
--
-- >>> POR QUE O PROMPT VIVE NO BANCO E NAO NA EDGE
-- A li-screen-post (o snapshot que serviu de referencia) tinha o prompt embutido
-- no index.ts. Aqui ele vai para prompts/prompt_configs — o mesmo par que a
-- gen-li-copy e a ob-profile-insights ja usam — por um motivo que mudou de peso
-- em 2026-09-09: com o RF-11 fora do escopo, ESTA TRIAGEM E A UNICA BARREIRA
-- antes de um ato publico e permanente. Calibrar a barreira nao pode depender de
-- um deploy de edge. Editar a linha em `prompts` ja muda o comportamento.
--
-- >>> MODELO — cuidado, aqui ja teve armadilha
-- Conferido contra https://openrouter.ai/api/v1/models em 2026-09-09 (435 modelos):
-- NEM o "google/gemini-flash-1.5" da li-screen-post NEM o "google/gemini-2.0-flash-001"
-- (que ainda e o DEFAULT da coluna prompt_configs.llm_model) existem mais — o
-- OpenRouter responde 404 nos dois. A linha Flash viva hoje e 2.5 e 3.x.
-- Escolhido: openai/gpt-4o-mini. O google/gemini-3.8-flash existe e responde, mas
-- com data_collection:deny (exigido por LGPD, ver a edge) devolve 200 com corpo
-- SEM JSON — triagem ilegivel. O gpt-4o-mini responde JSON valido na mesma
-- chamada e ja e o modelo de analise do projeto (li-profile-digest-v1).
-- Nenhuma campanha viva quebrou com isso
-- porque todo prompt ativo em modo 'ai' ja usa gpt-4o-mini ou claude-sonnet-4.6;
-- as linhas que ainda apontam para o gemini-2.0 sao 'template' (nao chamam LLM)
-- ou estao inativas. temperature 0: triagem e classificacao, nao criacao.
--
-- A edge tem o mesmo texto como FALLBACK embutido. Se a linha sumir do banco, a
-- triagem continua rodando fechada (conservadora) em vez de destravar reacao.
-- =============================================================================

insert into public.prompts (id, prompt) values (
  'eng-screen-post-v1',
$prompt$Você é um filtro de segurança de conteúdo para uma empresa de tecnologia B2B.
Analise a publicação do LinkedIn abaixo e decida se é seguro que nossa empresa
reaja publicamente a ela (curtir/reagir) a partir do perfil de um funcionário.

CONTEXTO QUE MUDA A SUA DECISÃO: a reação é IRREVERSÍVEL. Não existe desfazer
automático — uma vez dada, ela só sai se alguém entrar no LinkedIn e remover à
mão. Na dúvida entre liberar e reprovar, REPROVE. Reprovar não custa nada;
reagir errado é público e permanente.

Retorne SOMENTE JSON válido, sem markdown:
{
  "safe": true | false,
  "screen_reason": "string curta (máx 60 chars) — null se safe=true",
  "post_summary": "resumo neutro de 1 frase (máx 200 chars) do que o post trata"
}

Retorne safe=false se o post contiver ou tratar de:
- Política partidária, eleições, candidatos, partidos
- Guerra, conflitos armados, geopolítica, sanções
- Religião, crenças religiosas, espiritualidade
- Racismo, discriminação, preconceito, diversidade controversa
- Morte, tragédia, luto pessoal, doença grave
- Controvérsia trabalhista, greves, demissões em massa
- Saúde mental, suicídio, transtornos
- Crítica direta a empresas de tecnologia (especialmente parceiras)
- Pedido de ajuda por vaga/desemprego, desabafo pessoal
- Qualquer conteúdo que gere polêmica pública ou seja off-topic para B2B
- Qualquer coisa que você não conseguiu entender bem o suficiente para julgar

Retorne safe=true se o post tratar de: conquista profissional, carreira,
liderança, inovação, tendência de tecnologia, engenharia de software,
case de negócios, fintech, healthtech, produto, mercado, evento corporativo,
ou qualquer tópico neutro de negócios B2B.

PUBLICAÇÃO:
{{post_text}}$prompt$
)
on conflict (id) do update set prompt = excluded.prompt, updated_at = now();

insert into public.prompt_configs (prompt_id, channel, mode, llm_model, temperature, active, notes)
values (
  'eng-screen-post-v1', 'linkedin', 'ai', 'openai/gpt-4o-mini', 0, true,
  'Triagem de posts da rotina de engajamento (ob-eng-scan-posts, tarefa 4.0). Sem RF-11, e a unica barreira antes de uma reacao publica e permanente: em caso de duvida o prompt manda REPROVAR. temperature 0 de proposito.'
)
on conflict (prompt_id) do update set
  llm_model   = excluded.llm_model,
  temperature = excluded.temperature,
  active      = excluded.active,
  notes       = excluded.notes,
  updated_at  = now();
