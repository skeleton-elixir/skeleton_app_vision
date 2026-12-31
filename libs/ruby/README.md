# skeleton-app-vision (Ruby)

Sends your application's inventory (gems, Ruby, OpenSSL and Linux packages) to a
[skeleton-app-vision](https://github.com/skeleton-elixir/skeleton_app_vision) server, which tells you what is
vulnerable. Only names and versions. No dependencies.

[Português](README.pt-BR.md)

```bash
bundle add skeleton_app_vision
```

Create a **Ruby** application in the server's Tokens screen and set:

```bash
SKELETON_APP_VISION_URL=https://vision.example.com
SKELETON_APP_VISION_TOKEN=avt_...
SKELETON_APP_VISION_ENV=production   # optional
```

Call it once when the application starts (in Rails, `config/initializers/skeleton_app_vision.rb`). It runs in the background and never raises:

```ruby
SkeletonAppVision.report_in_background
```

Or without touching the code, before starting the application:

```bash
bundle exec skeleton-app-vision   # --dry-run only prints, --strict fails when it cannot send
```

Run it in the application folder, in the same container: it reads `Gemfile.lock`.
