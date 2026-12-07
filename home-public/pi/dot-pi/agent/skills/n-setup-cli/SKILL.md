---
name: n-setup-cli
description: Load context for building a Python CLI
disable-model-invocation: true
---
We're working on a Linux/OSX CLI using Python. Guidelines:

- Don't add any new dependencies to the project, the user will do that themselves when required. If you just have the standard library, that is often fine.
- Be terse with comments. Only public functions might need a docblock. Inline comments not generally needed on functions less than 20 lines.
- Using unix pipes and intermediate data representations is good. So replace `my-cli.py download-and-aggregate` with `my-cli.py download | my-cli.py aggregate`. That way we can cache data and inspect intermediate results. CSV is preferred for tabular output with a small number of columns. JSONLD if tabular with a larger number or nested data. JSON otherwise.
- Prefer a single file with multiple sub-commands rather than one file per command.
- Only include progress statements if command invocation is going to take more than 30 seconds or so. Otherwise, just be terse in output. See logging.py below if we need progress statements.
- No emojis.

We have these reference files:

- [CLI Scaffolding](references/cli-scaffolding.py) - Use this pattern to set up a brand new CLI.
- [HTTP Client](references/stdlib-http-client.py) - Use this if we need to wrap an API.
- [HTTP Client](references/logging.py) - Use this if we need to log slow processes.
