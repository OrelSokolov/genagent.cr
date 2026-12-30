# genagent

[![CI](https://github.com/OrelSokolov/genagent.cr/actions/workflows/ci.yml/badge.svg)](https://github.com/OrelSokolov/genagent.cr/actions/workflows/ci.yml)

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

Перед использованием ядра хост передаёт имя агента — единственный аргумент,
из которого выводится вся «брендовая» идентичность ядра:

```crystal
GenAgent::Brand.configure("H2Code")
```

Из имени выводятся:

- отображаемое имя в промптах и описаниях инструментов — `Brand.product_name`;
- slug и префикс env-переменных — `Brand.slug` / `Brand.env_prefix`
  (`h2code` / `H2CODE`): ядро читает `<PREFIX>_PROVIDER`, `<PREFIX>_LANG`,
  `<PREFIX>_DEBUG` и т.д. через `Brand.env`;
- каталог данных — env `<PREFIX>_HOME`, dir `~/.<slug>`
  (H2Code → `H2CODE_HOME` / `.h2code`);
- имена git-веток и remote форк-песочниц (`<slug>-<session-id>`, `<slug>-main`),
  User-Agent, тег `<slug>-skill-loaded` и плейсхолдеры скиллов `${<PREFIX>_SKILL_DIR}`.

Каталог данных можно переопределить отдельно: `GenAgent::Home.configure(env:, dir:)`.
В строках локалей имя продукта не зашито — используются плейсхолдеры
`%{product}`, `%{slug}`, `%{env}`, `%{home_dir}`, которые `I18n.t` подставляет сам.
По умолчанию (без вызова хоста) ядро нейтрально: `GenAgent` / `GENAGENT_*` / `.genagent`.

## Сборка и тесты

```bash
crystal spec
```