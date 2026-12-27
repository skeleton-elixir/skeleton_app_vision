# Onde consultar vulnerabilidades

Consulte mais de uma fonte quando der, e **cite a fonte em `evidence`**.

## Dependências (Hex e npm)

- **OSV.dev** (https://osv.dev): cobre Hex e npm e devolve os `aliases` (CVE, GHSA) de cada registro.
  Consulta por pacote e versão exata:

  ```
  POST https://api.osv.dev/v1/query
  {"version": "1.16.0", "package": {"name": "plug", "ecosystem": "Hex"}}
  ```

  Os ecossistemas são `Hex` e `npm`. Cada resultado traz `id`, `aliases`, `summary` e, em `affected[].ranges`,
  os eventos `introduced` e `fixed` (a primeira versão corrigida é o `fixed`). Detalhe de um registro:
  `GET https://api.osv.dev/v1/vulns/<id>`.
- **GitHub Advisories** (https://github.com/advisories): confirma o GHSA, a severidade e as versões afetadas.
- **Hex**: advisories de pacotes Elixir também aparecem em `mix hex.audit` (retirados) e no repositório
  `erlef/security-advisories`.
- **NVD** (https://nvd.nist.gov) para a pontuação CVSS oficial do CVE.

## Sistema operacional e imagem base

- **Debian**: https://security-tracker.debian.org (consulte pelo pacote e pela release, ex.: `bookworm`).
- **Alpine**: https://secdb.alpinelinux.org (por release, ex.: `v3.18`).
- Na OSV, distros usam o ecossistema com a release (por exemplo `Debian:12`, `Alpine:v3.18`). Se a consulta
  voltar vazia sem motivo, confira o nome exato na lista de ecossistemas da OSV.
- Um pacote do SO só é "corrigido" na versão **da distro** (ex.: `3.0.15-1~deb12u1`), que não é a versão do
  upstream. Compare com a versão que o inventário mostra.

## Runtime

- **Erlang/OTP**: https://erlang.org/security e os advisories do repositório `erlang/otp`.
- **Elixir**: advisories do repositório `elixir-lang/elixir`.
- **Node.js**: https://nodejs.org/en/blog/vulnerability

## Como relatar o que você achou

- `advisory_id`: o **CVE** quando existir; senão o GHSA ou o id da OSV.
- `aliases`: todos os outros ids da mesma vulnerabilidade.
- `fixed_in`: a primeira versão corrigida **na linha que a aplicação usa** (se a 1.16.x foi corrigida na
  1.16.2 e a 1.17.x na 1.17.1, use 1.16.2 para quem está na 1.16).
- `evidence`: o link da fonte e, se houver, por que é ou não alcançável.
