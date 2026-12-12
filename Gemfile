source 'https://rubygems.org'
git_source(:github) { |repo| "https://github.com/#{repo}.git" }

ruby '3.2.2'
# Postgresql
gem 'pg', '>= 0.18', '< 2.0'
# Bundle edge Rails instead: gem 'rails', github: 'rails/rails'
gem 'rails', '~> 6.0.3', '>= 6.0.3.6'
# Use sqlite3 as the database for Active Record
# Use Puma as the app server
gem 'active_model_serializers', '~> 0.10.0'
gem 'puma', '~> 4.1'
# Build JSON APIs with ease. Read more: https://github.com/rails/jbuilder
# gem 'jbuilder', '~> 2.7'
# Redis: required by Action Cable in production (cable.yml uses adapter: redis)
gem 'redis', '~> 4.8'
# Use Active Model has_secure_password
# gem 'bcrypt', '~> 3.1.7'
# Use Json Web Token (JWT) for token based authentication
gem 'jwt'
gem 'simple_command'
gem 'rack-cors'
gem 'carrierwave'
gem 'psych', '~> 3.3.4'

# Use ActiveModel has_secure_password
gem 'bcrypt', '~> 3.1.16'
# Use Active Storage variant
# gem 'image_processing', '~> 1.2'

gem 'whenever', require: false

# Web Push (notificações no navegador/PWA — lembretes de sessão)
gem 'web-push'

# Reduces boot times through caching; required in config/boot.rb
gem 'bootsnap', '>= 1.4.2', require: false
gem 'geocoder'

gem 'fastimage'

gem 'google_drive'

# V8 embutido: roda o núcleo das regras de magia (o mesmo TS do jogo, empacotado em vendor/regras/regras-magias.js) no
# servidor, que vira a autoridade da conjuração (doc 56). Não roda no Windows: usar pelo Docker.
gem 'mini_racer', '~> 0.16'

# SDK oficial da Anthropic: o assistente de regras (POST /api/v1/assistente)
gem 'anthropic', '~> 2.17', require: false # carregada em config/initializers/anthropic.rb
# Use Rack CORS for handling Cross-Origin Resource Sharing (CORS), making cross-origin AJAX possible
# gem 'rack-cors'
group :test do
  gem 'database_cleaner-active_record'
  gem "shoulda-matchers", require: false
end

group :development, :test do
  gem 'rspec-rails'
  gem 'faker'
  gem 'factory_bot_rails'
end

group :development do
  gem 'listen', '~> 3.2'
  # Spring speeds up development by keeping your application running in the background. Read more: https://github.com/rails/spring
  gem 'spring'
  gem 'spring-watcher-listen', '~> 2.0.0'
end

# Windows does not include zoneinfo files, so bundle the tzinfo-data gem
gem 'tzinfo-data', platforms: [:mingw, :mswin, :x64_mingw, :jruby]
