# skeleton-app-vision (Ruby)

Envia o inventário da sua aplicação (gems, Ruby, OpenSSL e pacotes do Linux) a um servidor
[skeleton-app-vision](https://github.com/skeleton-elixir/skeleton_app_vision), que diz o que está vulnerável.
Só nomes e versões. Sem dependências.

[English](README.md)

```bash
bundle add skeleton_app_vision
```

Cadastre uma aplicação **Ruby** na tela Tokens do servidor e defina:

```bash
SKELETON_APP_VISION_URL=https://vision.exemplo.com
SKELETON_APP_VISION_TOKEN=avt_...
SKELETON_APP_VISION_ENV=production   # opcional
```

Chame uma vez quando a aplicação subir (no Rails, `config/initializers/skeleton_app_vision.rb`). Roda em segundo plano e nunca levanta erro:

```ruby
SkeletonAppVision.report_in_background
```

Ou sem mexer no código, antes de iniciar a aplicação:

```bash
bundle exec skeleton-app-vision   # --dry-run só imprime, --strict falha quando não consegue enviar
```

Rode na pasta da aplicação, no mesmo container: ele lê o `Gemfile.lock`.
