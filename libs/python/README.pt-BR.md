# skeleton-app-vision (Python)

Envia o inventário da sua aplicação (pacotes instalados, Python, OpenSSL e pacotes do Linux) a um servidor
[skeleton-app-vision](https://github.com/skeleton-elixir/skeleton_app_vision), que diz o que está vulnerável.
Só nomes e versões. Sem dependências.

[English](README.md)

```bash
pip install skeleton-app-vision
```

Cadastre uma aplicação **Python** na tela Tokens do servidor e defina:

```bash
SKELETON_APP_VISION_URL=https://vision.exemplo.com
SKELETON_APP_VISION_TOKEN=avt_...
SKELETON_APP_VISION_ENV=production   # opcional
```

Chame uma vez quando a aplicação subir. Roda em segundo plano e nunca levanta erro:

```python
import skeleton_app_vision

skeleton_app_vision.report_in_background()
```

Ou sem mexer no código, antes de iniciar a aplicação:

```bash
skeleton-app-vision            # --dry-run só imprime, --strict falha quando não consegue enviar
```

Rode onde a aplicação roda (mesmo virtualenv e container): é isso que ele inventaria.
