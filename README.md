# genagent

Общее ядро агентов на Crystal: agent loop, LLM-провайдеры, инструменты,
session store, permissions, MCP, config, sandbox, shell/process ports.
Без UI — хост-приложения (H2Code TUI/CLI, headless-демоны) подписываются
на события ядра и рендерят их сами.

## Подключение

Имя шарда — `genagent` (репозиторий — `genagent.cr`):

```yaml
dependencies:
  genagent:
    github: OrelSokolov/genagent.cr
```

Для локальной разработки — `path: ../genagent`.

## Настройка хостом

Перед использованием ядра хост настраивает два seam'а:

- `GenAgent::Home.configure(env:, dir:)` — каталог данных (config.json,
  sessions, exceptions). По умолчанию env `GENAGENT_HOME`, dir `.genagent`.
  H2Code выставляет `H2CODE_HOME` / `.h2code`.
- `GenAgent::Brand.product_name` — отображаемое имя продукта в промптах
  и User-Agent.

## Сборка и тесты

```bash
crystal spec
```