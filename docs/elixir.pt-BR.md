[English](elixir.md) | [Português (Brasil)](elixir.pt-BR.md)

# Lib Elixir (`skeleton_app_vision`)

Passo a passo completo, o que a lib envia e o que acontece se o skeleton-app-vision cair. Resumo em 3 passos no [README](../README.pt-BR.md).

**1. Adicione a dependência** no `mix.exs` do app. O repositório é público:

```elixir
defp deps do
  [
    {:skeleton_app_vision, github: "skeleton-elixir/skeleton_app_vision", sparse: "libs/elixir"}
  ]
end
```

```
mix deps.get
```

**2. Diga qual é o seu app** em `config/config.exs` (o nome do `app:` do seu `mix.exs`):

```elixir
config :skeleton_app_vision, otp_app: :nome_do_seu_app
```

O endereço do seu servidor vai em `SKELETON_APP_VISION_URL`, junto com o token:

```
SKELETON_APP_VISION_URL=https://vision.seu-dominio.com
SKELETON_APP_VISION_TOKEN=avt_...
```

**3. Rode o app** com ele:

```
SKELETON_APP_VISION_URL=http://localhost:4000 SKELETON_APP_VISION_TOKEN=avt_... mix phx.server
```

Cerca de 5 segundos depois de subir, aparece no log:

```
[skeleton_app_vision] inventory sent (new, 87 components)
```

**4. Confira.** Em `https://SEU-ENDERECO/tokens`, sob o nome da aplicação surge uma etiqueta com o
ambiente (`dev`, quando se roda com `mix`) e "agora há pouco".

**Em produção (Docker…):** coloque `SKELETON_APP_VISION_TOKEN` nas variáveis do serviço. O ambiente vira `production` sozinho, porque num release o `mix` não existe.

**O que a lib faz, e o que não faz:**
- Envia o inventário **quando o app sobe** e, depois, um sinal de vida (heartbeat) a cada 15 minutos.
  Versões não mudam enquanto o processo roda, por isso não há envio contínuo.
- No Linux, envia também os pacotes instalados (lidos de `/var/lib/dpkg/status` ou `/lib/apk/db/installed`, sem
  executar comandos) e a distribuição (`ID` e `VERSION_ID`), para o servidor cruzar com os avisos oficiais.
- Envia **só nomes e versões**: dependências Hex (com o caminho que trouxe cada uma), Elixir, OTP, sistema
  operacional e OpenSSL. Nunca código-fonte, variáveis de ambiente nem valores de configuração.
- **Nunca derruba o app.** Se o servidor estiver fora do ar, ela registra um aviso e tenta de novo.
- Sem `SKELETON_APP_VISION_TOKEN`, **fica inativa** e só registra o motivo. É seguro deixar a dependência
  instalada em desenvolvimento.

## Se o skeleton-app-vision estiver fora do ar

**A sua aplicação não sofre nenhum efeito.** O único sinal é **uma linha de `Logger.error`** (que o Sentry
e o AppSignal capturam), e mais nada:

- Tudo roda num processo próprio da lib. A aplicação nunca espera por ela, e o boot não é atrasado.
- Erro, `exit` e `throw` dentro da lib são capturados. Se o processo da lib morrer, o supervisor **não**
  tenta de novo (num release, reinícios em excesso poderiam derrubar a VM); a lib só fica quieta.
- Servidor fora do ar, DNS inexistente, conexão que nunca responde ou resposta de proxy em HTML: tudo vira
  uma falha com nova tentativa (30 s, 1 min, 2 min… até 15 min), com timeout curto.
- Para não inundar o rastreador, o erro é registrado na **1ª falha e depois a cada 10ª**; as demais ficam
  em nível `debug`. Quando o servidor volta, há uma linha `info` avisando.

Isso é coberto por testes de falhas reais (porta fechada, servidor que aceita e não responde, resposta
inválida, erros dentro da requisição) e foi medido numa aplicação de verdade: o app seguiu sem atraso
perceptível enquanto o servidor estava fora.
