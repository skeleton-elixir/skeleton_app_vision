[English](severity-and-reachability.md) | [Português (Brasil)](severity-and-reachability.pt-BR.md)

# Severidade e alcançabilidade

## Severidade (`severity`)

Parta da severidade do advisory (CVSS), então ajuste com o contexto:

| Valor | Quando |
|---|---|
| `critical` | Execução remota de código ou vazamento total, explorável sem autenticação, em componente exposto. |
| `high` | Impacto grande (bypass de autenticação, escrita arbitrária, negação de serviço fácil) ou crítico mas exige condição difícil. |
| `medium` | Impacto limitado ou exige condições específicas (configuração incomum, acesso prévio). |
| `low` | Impacto pequeno ou difícil de explorar. |
| `info` | Não é vulnerabilidade, mas merece registro (pacote abandonado, versão fora de suporte). |

Não rebaixe severidade só porque "provavelmente não usamos". Isso é alcançabilidade, e se registra à parte.

## Alcançabilidade (`reachability`)

Responde: **a aplicação chama a função vulnerável?**

- `reachable`: há evidência de que o código (ou uma dependência que ele usa) chama o trecho afetado. Descreva
  o caminho em `evidence` (ex.: `Plug.Parsers.MULTIPART.parse/5 ← Endpoint`).
- `unreachable`: há evidência de que o trecho afetado **não** é usado (ex.: o advisory afeta só o servidor de
  desenvolvimento e a aplicação roda o build de produção).
- `unknown`: **o padrão.** Use quando não houver evidência, e é o caso mais comum. Não deduza.

Como verificar com o código (quando você o tem): ache onde o pacote é importado (`grep` por `import`, `require`,
`alias` ou o módulo do pacote), siga até a função citada no advisory e veja se algum caminho do app a chama.
Registre o resultado e o caminho em `evidence` (ex.: `lib/app_web/endpoint.ex:14 → Plug.Parsers`). Se o
advisory não diz qual função é afetada, não adivinhe: use `unknown`.

Como a alcançabilidade muda a prioridade:

- `reachable` + `critical`/`high`: topo da lista, "corrigir agora".
- `unreachable`: continue reportando (a versão ainda está vulnerável, e o código pode mudar), mas com prioridade
  menor e a evidência registrada. Só use `dismiss_finding` se for realmente um falso positivo ou risco aceito.
- `unknown`: priorize pela severidade; diga que a alcançabilidade não foi verificada.

## Dimensionar o impacto

`find_package` lista as aplicações com o pacote e as versões. Uma vulnerabilidade presente em várias
aplicações vale mais atenção do que a mesma em uma só, e a correção pode ser coordenada.

O servidor já copia o achado para as outras aplicações que usam o pacote (`origin: "propagated"`): `exact` na
mesma versão, `probable` abaixo da `fixed_in`. Trate `probable` como hipótese a confirmar. Propagado nunca
traz `reachability`: isso depende do código de cada aplicação.
