[English](ai-and-alerts.md) | [Português (Brasil)](ai-and-alerts.pt-BR.md)

# IA (MCP), achados, avisos e limites

Como conectar uma IA e o que o skeleton-app-vision faz com os achados e com os avisos.

Na tela **Tokens → Acesso de IA (MCP)**, crie um acesso (outro token, `avm_…`, separado do token da aplicação). A própria
tela traz exemplos de configuração para Claude Code, Cursor, Claude Desktop e clientes genéricos. O
endpoint é `https://SEU-ENDERECO/mcp` (Streamable HTTP, `Authorization: Bearer avm_…`).

A IA ganha ferramentas para consultar o inventário (`list_applications`, `list_components`,
`find_package`, `get_dependency_path`, `find_application_by_repository`…), gravar e comparar achados (`list_findings`, `submit_findings`,
`dismiss_finding`) e a skill `skeleton-app-vision-security-review`, que ensina o fluxo de revisão de segurança.

**Um achado vale para todas as aplicações com o mesmo pacote.** Quando uma IA grava um achado, o skeleton-app-vision o
copia sozinho para as outras aplicações e ambientes que usam o pacote (`origin: "propagated"`): `exact` se a
versão é a mesma, `probable` se está abaixo da corrigida (use `affected_from` para limitar a faixa). Vale
também para aplicações que reportarem depois. Alcançabilidade não se propaga: a IA confirma app a app, e o
achado passa a `confirmed`. Descartar e resolver continuam por aplicação.

**Claude Code dentro do projeto.** Se o código da aplicação é desenvolvido com o Claude Code, ele pode
trabalhar direto no repositório: roda `git remote get-url origin`, chama `find_application_by_repository` e
descobre qual aplicação do skeleton-app-vision é aquela pasta (em qualquer forma de escrita do endereço: https, ssh, com
ou sem `.git`). Daí lê os achados abertos, confere a alcançabilidade **no próprio código**, aplica a atualização e
roda os testes. O achado só vira "resolvido" quando a aplicação sobe de novo com a versão nova.

## Tela de achados, avisos e limites

- **Achados** (`/findings`): todos os achados de todas as aplicações, em abas (abertos, resolvidos, descartados)
  e com filtro por aplicação. Mostra o que foi propagado de outra aplicação e como cada resolvido foi resolvido.
  Um achado **descartado** pela IA pode ser **reaberto** por você ali.
- **Permissão do acesso de IA:** ao criar o acesso em **Tokens**, escolha *Leitura e gravação* ou *Somente leitura*.
  O somente leitura consulta tudo, mas não grava nem descarta achados. A IA nunca apaga um achado: descartar
  só muda o status e guarda o motivo.
- **Aviso ativo (opcional), na engrenagem do cabeçalho → Configurações:** cole a URL do webhook de entrada do
  Slack, Discord ou n8n, escolha o que avisar e use **Enviar mensagem de teste**. O skeleton-app-vision avisa quando
  surge um achado **crítico ou alto** (inclusive os propagados) e quando uma aplicação **Elixir** passa de N
  horas (padrão 6) sem reportar; cada parada gera um aviso só. A URL guarda o segredo do canal, então depois
  de salva aparece mascarada. Quem preferir pode definir `NOTIFY_WEBHOOK_URL` e `STALE_AFTER_HOURS` na stack
  (o que estiver salvo na tela vale mais). A falha do webhook nunca afeta o resto.
- **Silenciar um ambiente:** em **Tokens**, cada ambiente tem um sino. Desligado, ele não gera aviso de achado
  novo nem de "parou de reportar". Ambientes `dev`, `development`, `test` e `local` já nascem silenciados
  (o notebook fechado não é uma aplicação fora do ar); `staging` e `production` nascem com os avisos ligados.
- **Saúde:** `GET /up` responde sem login (`{"status":"ok"}`, ou 503 se o banco não responder). Use no monitor de
  uptime.
- **Limites:** `/api/ingest` aceita 60 requisições por minuto por token (300 por IP) e `/mcp` aceita 300 por
  minuto por token (600 por IP); acima disso responde `429` com `retry-after`. As libs tratam como falha de
  conexão: log e nova tentativa, sem afetar a aplicação.
- **Histórico:** o skeleton-app-vision guarda os 20 inventários mais recentes de cada ambiente (o atual nunca é apagado).
