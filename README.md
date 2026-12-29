# Claude Code container

Run [Claude Code](https://code.claude.com/docs/en/overview) in a throwaway Docker container. Claude sees only the directories you mount, runs as your own user, and leaves your host installation alone. Your login, settings and sessions are kept in a directory on the host.

You need Docker and a Claude account, an API key, or access through a supported cloud provider.

## Quick start

```bash
git clone https://github.com/ophiosdev/claude-code-container.git ~/claude-code-container
export CLAUDE_IMAGE="ghcr.io/ophiosdev/claude-code:latest"
source ~/claude-code-container/claude-aliases.bashrc

cd ~/projects/my-app
claude-box
```

On the first start, Claude asks you to log in. The login is saved in `~/.config/claude-box` and reused the next time.

To make the commands permanent, see [Shell aliases](#shell-aliases). To use Docker directly, see [Run without the aliases](#run-without-the-aliases).

## What is in the image

| Component | Purpose |
| --- | --- |
| Claude Code | Installed with the native installer. Self-updates are turned off; pull or build a new image instead. |
| Bun | Base image. `node`, `npm`, `yarn` and `pnpm` point to Bun, and `npx` runs `bunx`. Node.js and npm are not installed. |
| Python 3.12, uv, mise | Python and tool version management. |
| [RTK](https://github.com/rtk-ai/rtk) | Shortens command output to save tokens. A hook applies it to Claude's Bash commands. |
| AgentShield | Scans the Claude configuration at startup. |
| graphify | Available in Claude as the `/graphify` skill. |
| [moli](https://github.com/lexmount/moli) | Headless browser. Claude uses it through the `moli-webfetch` and `moli-websearch` skills. |
| [anydoc](https://github.com/firecrawl/anydoc) | Converts Word, Excel, PowerPoint, PDF and other documents to Markdown. Claude uses it through the `convert-documents-to-markdown` skill. |
| [skills-cli](https://github.com/ophiosdev/skills-cli) | Installs more skills with the `skills` command. See [Skills](#skills). |
| git, git-lfs, make, jq, ripgrep, curl, unzip | Common command line tools. |

### Image tags

Images are published at `ghcr.io/ophiosdev/claude-code` for `linux/amd64`. The tags follow the Claude Code version:

| Tag | Example | Moves when |
| --- | --- | --- |
| Full version | `2.1.358` | The image for that version is rebuilt |
| Minor version | `2.1` | A new `2.1.x` is published |
| Major version | `2` | A new `2.x` is published |
| `latest` | `latest` | The highest version is published or rebuilt |

Older versions may be deleted by a scheduled cleanup job.

## Shell aliases

`claude-aliases.bashrc` adds commands that start the container with the right user, mounts and security options. It works in Bash and Zsh.

### Install

1. Clone this repository, or copy `claude-aliases.bashrc` to a place of your choice.

2. Add these lines to `~/.bashrc` or `~/.zshrc`. Settings must come before the `source` line.

   ```bash
   export CLAUDE_IMAGE="ghcr.io/ophiosdev/claude-code:latest"
   source ~/claude-code-container/claude-aliases.bashrc
   ```

   Leave out the `CLAUDE_IMAGE` line if you build the image yourself. The default is `claude-code:local`, which is what `make build` creates.

3. Open a new terminal and check that the container starts:

   ```bash
   claude-box --version
   ```

To update the published image later, run `docker pull ghcr.io/ophiosdev/claude-code:latest`.

### Commands

Each profile gets the first three commands. The default profile is `claude-box`. `claude-box-root` exists once and works for the containers of all profiles.

| Command | What it does |
| --- | --- |
| `claude-box` | Starts Claude Code. |
| `claude-box-yolo` | Starts Claude Code with `--dangerously-skip-permissions`. Claude no longer asks before it acts. |
| `claude-box-sh` | Opens a Bash shell in a new container, as your own user. For root, use `claude-box-root`. |
| `claude-box-root <container>` | Opens a root shell in a running container. See [Run commands as root](#run-commands-as-root). |

`claude-box-yolo` can change or delete anything in the mounted directories, and it has network access. Use it only on projects you can restore.

### Everyday use

Start Claude in the current directory:

```bash
claude-box
```

Pass options to Claude:

```bash
claude-box --continue
claude-box -p "Explain what this project does"
```

Work in another directory, or in several. Claude starts in the first one:

```bash
claude-box ~/projects/api
claude-box ~/projects/api ~/projects/shared-lib
```

Combine directories and options:

```bash
claude-box ~/projects/api -p "List the open TODOs"
```

Run one command in the container:

```bash
claude-box-sh -c 'python --version'
```

Directories have the same path in the container as on the host. The aliases refuse to mount your home directory or any directory above it, because that would expose your SSH keys and saved credentials.

### When you need `--`

The arguments are read in this order:

```text
claude-box [directories] [Claude options]
claude-box [directories] [Docker options] -- [Claude arguments]
```

Use `--` in two cases.

**Claude subcommands.** Without `--`, a plain first word is taken as a directory:

```bash
claude-box -- mcp list
claude-box -- doctor
```

**Docker options.** Everything between the directories and `--` goes to `docker run`:

```bash
claude-box -p 3000:3000 --
claude-box -e MY_VARIABLE=value -- --continue
claude-box ~/projects/api -v ~/data:/data:ro -- -p "Summarize the files in /data"
```

The first example publishes port 3000. Without the `--` at the end, `-p 3000:3000` would go to Claude.

### Profiles

Profiles keep accounts apart, for example private and work. Each has its own login, settings and sessions. List them before the `source` line:

```bash
export CLAUDE_PROFILES="claude-box work"
source ~/claude-code-container/claude-aliases.bashrc
```

This also creates `work`, `work-yolo` and `work-sh`.

| Profile | Directory on the host |
| --- | --- |
| `claude-box` | `~/.config/claude-box` |
| `work` | `~/.config/claude-box-work` |

The directory is mounted at `/home/bun/.claude`. A container sees only the directory of its own profile.

Choose names that do not hide a command you already use. If you want a shorter name for the default profile, add your own alias after the `source` line:

```bash
alias ccbox=claude-box
```

### API keys and tokens

You do not need this section if you log in interactively.

Each profile can have a file with an API key or an OAuth token. The files sit next to the profile directory, so they are not mounted into the container:

| Profile | API key | OAuth token |
| --- | --- | --- |
| `claude-box` | `~/.config/claude-box.anthropic_api_key` | `~/.config/claude-box.claude_code_oauth_token` |
| `work` | `~/.config/claude-box-work.anthropic_api_key` | `~/.config/claude-box-work.claude_code_oauth_token` |

Create a file without leaving the key in your shell history. Run the command, paste the key, press Enter, then Ctrl+D:

```bash
(umask 077 && cat > ~/.config/claude-box.anthropic_api_key)
```

To get an OAuth token for your Claude subscription, run `claude-box -- setup-token`.

Use one file per profile. If a profile has either file, `ANTHROPIC_API_KEY` and `CLAUDE_CODE_OAUTH_TOKEN` from your shell are ignored. If it has neither, those two variables are passed to the container.

The key is an environment variable inside the container. Claude and every command it runs can read it.

### Alias settings

Set these before the `source` line:

| Variable | Default | Purpose |
| --- | --- | --- |
| `CLAUDE_IMAGE` | `claude-code:local` | Image to start. |
| `CLAUDE_PROFILES` | `claude-box` | Profile names, separated by spaces. |
| `CLAUDE_BOX_CONFIG_DIR` | `~/.config/claude-box` | Directory of the default profile. Other profiles add `-<profile>` to it. Follows `XDG_CONFIG_HOME` if that is set. |

These are read at every start. Export them, or set them for one run:

| Variable | Purpose |
| --- | --- |
| `CLAUDE_EXTRA_ARGS` | Extra options for Claude, separated by spaces. Quotes are not supported. |
| `DOCKER_EXTRA_ARGS` | Extra options for `docker run`, separated by spaces. Quotes are not supported. |
| `SCAN_PROMPT` | When to ask before Claude starts: `never`, `error`, `warn` (default) or `always`. See [Startup scan](#startup-scan). |
| `DISABLE_SCAN=1` | Skips the startup scan. |
| `DISABLE_NOTICE=1` | Hides the line with the profile and Git identity. |
| `DISABLE_GVISOR=1` | Uses the default Docker runtime even if gVisor is installed. |
| `FORCE_RESET_SESSIONS=1` | Deletes the profile's sessions, plans, memory and caches before starting. Login and settings stay. |

For example:

```bash
CLAUDE_EXTRA_ARGS="--model opus" claude-box
```

If gVisor is installed, the aliases use it automatically. See [Stronger isolation with gVisor](#stronger-isolation-with-gvisor).

### Uninstall

Remove the lines from your shell configuration and open a new terminal. Profile directories and key files stay in `~/.config` until you delete them.

## MCP servers

MCP servers give Claude extra tools, for example access to an issue tracker or a database. You add them with `claude mcp`. With the aliases, put `--` in front of `mcp`:

```bash
claude-box -- mcp add --scope user --transport http context7 https://mcp.context7.com/mcp
claude-box -- mcp list
```

The server is saved in the profile directory and is there the next time you start `claude-box`.

### Choose where a server is available

The `--scope` option decides which projects and profiles can use the server:

| Scope | Projects | Profiles | Saved in |
| --- | --- | --- | --- |
| `--scope user` | All | Only the profile you used | `.claude.json` in the profile directory |
| `--scope local` (default) | Only the current one | Only the profile you used | `.claude.json` in the profile directory |
| `--scope project` | Only the current one | All | `.mcp.json` in the project |

For `local` and `project`, run the command in the project directory.

Commit `.mcp.json` to share its servers with your team. Claude asks for approval before it uses them for the first time. With `-p` it does not ask, so check the file before you use `-p` in a project you do not trust.

### Add servers to different profiles

Use the command of the profile. This adds one server to `claude-box` and another to `work`:

```bash
claude-box -- mcp add --scope user --transport http context7 https://mcp.context7.com/mcp
work -- mcp add --scope user --transport http sentry https://mcp.sentry.dev/mcp
```

`claude-box` does not see `sentry`, and `work` does not see `context7`. To use a server in both profiles, add it to each one:

```bash
claude-box -- mcp add --scope user time -- uvx mcp-server-time
work -- mcp add --scope user time -- uvx mcp-server-time
```

`work` exists only if you listed it in `CLAUDE_PROFILES`. See [Profiles](#profiles).

If you log in with a claude.ai account, Claude also loads the connectors of that account. Each profile gets the connectors of its own account.

### Keep servers out of the repository

A project's `.mcp.json` usually ends up in Git. To keep a server to yourself, save it in a profile with `--scope local`. Run the command in the project directory:

```bash
cd ~/src/my-project
work -- mcp add --scope local time -- uvx mcp-server-time
```

This creates no file in the project. The server is saved in `~/.config/claude-box-work/.claude.json` on the host, under the path of the project. Only `work` sees it, and only in this project. If you move the project, add the server again.

If you already have the server as JSON, use `add-json`:

```bash
work -- mcp add-json --scope local time '{"command":"uvx","args":["mcp-server-time"]}'
```

To use the server in all projects of the profile, replace `local` with `user`.

### Servers that run in the container

Some servers are programs that Claude starts itself. Put a second `--` before the program:

```bash
claude-box -- mcp add --scope user time -- uvx mcp-server-time
claude-box -- mcp add --scope user everything -- npx -y @modelcontextprotocol/server-everything
```

- `npx` and `uvx` work. `npx` uses Bun, so a server that needs the real Node.js may fail.
- The packages are downloaded again in every new container, so the first connection takes a moment.
- Servers that start with `docker run` do not work, because the image has no Docker.
- The server can read only the directories you mounted.

### Servers that need a login

Add the server first, then log in with the same profile:

```bash
work -- mcp login sentry
```

Open the printed address in your browser and sign in. The browser then shows a connection error, because it cannot reach the container. Copy the full address from the address bar and paste it into the terminal.

The login is saved in the profile. Other profiles need their own login.

### Servers that need a key

Do not write keys into `.mcp.json`. Save the name of a variable instead, and give the container its value at every start.

First, register the server. Type `${EXAMPLE_TOKEN}` exactly like this, not your key. The single quotes keep your shell from replacing it:

```bash
claude-box -- mcp add --scope project --transport http example https://example.com/mcp \
  --header 'Authorization: Bearer ${EXAMPLE_TOKEN}'
```

Then put the key into a file outside the project, for example `~/.config/claude-box-mcp.env`, and run `chmod 600` on it:

```dotenv
EXAMPLE_TOKEN=your-key
```

Start Claude with this file:

```bash
claude-box --env-file ~/.config/claude-box-mcp.env --
```

The `--` at the end is required. To load the file at every start and for all profiles, add this to your shell configuration:

```bash
export DOCKER_EXTRA_ARGS="--env-file $HOME/.config/claude-box-mcp.env"
```

If you already set `DOCKER_EXTRA_ARGS`, add the option to the existing value.

If the variable is already exported in your shell, you can pass it by name instead of using a file:

```bash
export EXAMPLE_TOKEN=your-key
claude-box -e EXAMPLE_TOKEN --
```

Without the `export`, Docker passes nothing and shows no error. Claude then reports `Missing environment variables`.

For a server that runs as a program, you can use `--env` when you add it. The key is then saved as plain text in the profile directory:

```bash
claude-box -- mcp add --scope user my-server --env API_KEY=your-key -- npx -y my-mcp-server
```

Do not combine `--env` with `--scope project`, because the key would end up in `.mcp.json`.

### Servers that run on your host

In the container, `localhost` is the container itself. Use `host.docker.internal` for the host:

```bash
claude-box -- mcp add --scope user --transport http my-server http://host.docker.internal:8080/mcp
claude-box --add-host=host.docker.internal:host-gateway --
```

You need the `--add-host` option at every start on Linux. Docker Desktop does not need it. The server must also accept connections from Docker, so it must not listen only on `127.0.0.1`.

### Check and remove servers

```bash
claude-box -- mcp list
claude-box -- mcp get context7
claude-box -- mcp remove --scope user context7
```

In a running session, `/mcp` shows the servers and their status.

| Status | What to do |
| --- | --- |
| `Not checked (folder not trusted)` | Start `claude-box` in the project once and trust the folder. |
| `Pending approval` | Start `claude-box` in the project and approve the server. |
| `Missing environment variables` | Give the container the variable. See [Servers that need a key](#servers-that-need-a-key). |

The [Claude Code MCP documentation](https://code.claude.com/docs/en/mcp) describes all options.

## Run commands as root

Claude runs as your own user without any special rights, so it cannot install system packages. You can do that yourself from a second terminal while the container is running.

List the running containers to find the ID:

```bash
claude-box-root
```

Open a root shell in it. Replace `<container>` with the ID or name:

```bash
claude-box-root <container>
```

Install what you need, for example build tools:

```bash
apt-get update && apt-get install -y build-essential binutils libc6-dev pkg-config git-lfs perl
```

You can also run a single command without opening a shell:

```bash
claude-box-root <container> apt-get update
```

Claude can use the new programs right away. They are gone when the container stops. Put packages you always need into the [Dockerfile](Dockerfile) and [build the image](#build-the-image).

Only this shell has full rights. Claude's own process keeps its restrictions. Close the shell when you are done.

Without the aliases, use `docker ps` and this command:

```bash
docker exec -it --privileged -u 0:0 -w / -e HOME=/root <container> bash --norc
```

Do not leave out `HOME=/root` and `--norc`. Without them, the shell loads a `.bashrc` that Claude can change, and runs it as root.

### Root shell with fewer rights

If you know beforehand that you will install packages, start the container with only the rights that `apt-get` needs:

```bash
claude-box --cap-add=CHOWN --cap-add=DAC_OVERRIDE --cap-add=FOWNER --cap-add=SETUID --cap-add=SETGID --
```

Then use `docker exec` without `--privileged`:

```bash
docker exec -it -u 0:0 -w / -e HOME=/root <container> bash --norc
```

Claude cannot use these rights, because it does not run as root and cannot become root. Some packages may need more rights. Use `claude-box-root` for those.

## Run without the aliases

```bash
mkdir -p ~/.config/claude-box

docker run --rm -it \
  --cap-drop ALL \
  --security-opt no-new-privileges=true \
  -u "$(id -u):$(id -g)" \
  -v "$HOME/.config/claude-box:/home/bun/.claude" \
  -v "$PWD:$PWD" \
  -w "$PWD" \
  ghcr.io/ophiosdev/claude-code:latest
```

- `-u` makes Claude work with your user ID, so new files belong to you.
- The first `-v` keeps the login, settings and sessions. Without it, they are lost when the container stops.
- The second `-v` and `-w` mount the current directory and start Claude there.

To pass arguments, write out the `claude` command after the image name:

```bash
docker run --rm ghcr.io/ophiosdev/claude-code:latest claude --version
```

### Environment files

Put variables in a file and add `--env-file .env` to `docker run`, before the image name:

```dotenv
ANTHROPIC_API_KEY=your-api-key
```

Write one `NAME=value` per line. Do not use quotes, because Docker makes them part of the value. Keep the file out of Git and run `chmod 600 .env`.

## Configuration

### Claude settings

| Scope | File |
| --- | --- |
| All projects of a profile | `~/.config/claude-box/settings.json` on the host |
| One project, shared through Git | `.claude/settings.json` in the project |
| One project, only for you | `.claude/settings.local.json` in the project |

Project settings override profile settings. The [Claude Code settings documentation](https://code.claude.com/docs/en/settings) has the details.

The image has managed settings that these files cannot override:

- Claude's own Bash sandbox is off, because the container takes that role.
- The RTK hook is active.
- Default permissions apply. See [Default permissions](#default-permissions).

### Default permissions

The image comes with permission rules for all profiles and projects. Everything not listed here follows the normal Claude Code behavior.

| Action | Rule |
| --- | --- |
| Read files | Allowed |
| Edit files in the project directory and `/tmp` | Allowed |
| Read files with `.env` in their name, including `.env.example` | Blocked |
| Read Claude's own login files | Blocked |
| Edit files in `.git` | Blocked |
| `git add`, `git push` and `git reset` | Blocked |

`git commit` is not blocked. The blocks also apply to the `-yolo` commands.

The Git rules match text anywhere in the command, so they sometimes block harmless ones. For example, `git log --grep=address` is blocked because it contains `add`. Run such commands yourself outside the container.

The rules prevent mistakes, but they are not a hard barrier. A script that Claude runs can still read a `.env` file or call Git. Do not mount files that Claude must never see.

#### Add your own rules

Add rules to one of the files in [Claude settings](#claude-settings). This also blocks `git commit`:

```json
{
  "permissions": {
    "deny": ["Bash(*git *commit*)"]
  }
}
```

Keep the `*` before `git`. The RTK hook turns `git commit` into `rtk git commit`, and a rule without the `*` does not match that.

#### Replace the default rules

An `allow` rule in your settings cannot lift a block from the image. To change the defaults, write your own rules to a file on the host, for example `~/.config/claude-box-permissions.json`, and mount it over the one in the image. Add this to your shell configuration:

```bash
export DOCKER_EXTRA_ARGS="-v $HOME/.config/claude-box-permissions.json:/etc/claude-code/managed-settings.d/20-permissions.json:ro"
```

Your file replaces all default rules, so copy the ones you want to keep from the [Dockerfile](Dockerfile). To turn all of them off, put only `{}` in the file. The path must not contain spaces.

Run `/permissions` in a session to see the active rules. The [permissions documentation](https://code.claude.com/docs/en/permissions) explains the syntax.

### Configure one project

You can also keep the configuration in the project itself. Claude reads these files from the mounted directory, so they work with every profile. Create them in the project root on the host, then restart `claude-box`.

MCP servers go into `.mcp.json`:

```json
{
  "mcpServers": {
    "context7": { "type": "http", "url": "https://mcp.context7.com/mcp" },
    "time": { "command": "uvx", "args": ["mcp-server-time"] }
  }
}
```

Settings such as the model, permissions and environment variables go into `.claude/settings.json`:

```json
{
  "model": "opus",
  "permissions": {
    "allow": ["Bash(make test)"],
    "deny": ["Read(./.env)"]
  },
  "env": { "EXAMPLE_VARIABLE": "value" }
}
```

For settings that only you need, use `.claude/settings.local.json` with the same format and add it to `.gitignore`.

Official documentation:

- [MCP servers](https://code.claude.com/docs/en/mcp)
- [settings](https://code.claude.com/docs/en/settings)
- [permissions](https://code.claude.com/docs/en/permissions)
- [hooks](https://code.claude.com/docs/en/hooks)
- [skills](https://code.claude.com/docs/en/skills)
- [subagents](https://code.claude.com/docs/en/sub-agents) and
- [`CLAUDE.md`](https://code.claude.com/docs/en/memory)

### Skills

Skills teach Claude how to do a certain task. Install them with `skills` from a shell in the container:

```bash
claude-box-sh -c 'skills add vercel-labs/agent-skills -g -a claude-code'
```

- With `-g`, the skill is saved in the profile and works in all projects of that profile.
- Without `-g`, it is saved in the current project.

`skills find` searches for skills. Read a skill before you use it, because Claude follows its instructions. The [skills-cli documentation](https://github.com/ophiosdev/skills-cli) describes all commands.

### Git identity and shell setup

The container does not read your host's `~/.gitconfig` or `~/.bashrc`. To use your Git name and email, copy the file into the profile directory:

```bash
cp ~/.gitconfig ~/.config/claude-box/.gitconfig
```

A `.bashrc` in the same directory is loaded when the container starts.

SSH keys and other credentials are not mounted, so `git push` to a private remote does not work unless you provide access yourself.

### Startup scan

Before an interactive session, the container:

- scans the profile, including installed plugins, and the project's `.claude` directory with AgentShield
- warns if the project's `.claude` directory changes the API address or enables all project MCP servers
- warns about hidden Unicode characters in the project files, which can carry instructions you cannot see

Claude Code clears the screen when it starts, so the container asks first if the scan found a problem. `SCAN_PROMPT` controls when it asks:

| Value | Asks |
| --- | --- |
| `never` | Never. Claude always starts. |
| `error` | If AgentShield finds new critical problems, or the scan fails |
| `warn` (default) | As `error`, and for the other warnings in the list above |
| `always` | At every start, so that you can read the report |

For example, to ask only about errors, add this to your shell configuration:

```bash
export SCAN_PROMPT=error
```

Without the aliases, add `-e SCAN_PROMPT=error` to `docker run`.

If there are errors, you have three answers:

- `y` starts Claude once. The container asks again next time.
- `a` starts Claude and accepts the AgentShield findings. It asks again only when new ones appear. Accepted findings are saved in the profile, separately for each project.
- `n` or Enter stops the container.

Warnings cannot be accepted. If a project keeps causing the same harmless warning, use `error`.

The scan is skipped for `-p`, for shells, for subcommands such as `mcp`, and when the output is not a terminal.

### Telemetry

The image turns off Claude Code telemetry, error reporting and RTK telemetry. Requests to the model provider still leave the container.

## Microsoft Foundry, Bedrock and Vertex AI

Create an environment file for the provider. This is `~/.config/foundry.env` for Microsoft Foundry:

```dotenv
CLAUDE_CODE_USE_FOUNDRY=1
ANTHROPIC_FOUNDRY_RESOURCE=your-resource-name
ANTHROPIC_FOUNDRY_API_KEY=your-api-key

ANTHROPIC_DEFAULT_OPUS_MODEL=your-opus-deployment
ANTHROPIC_DEFAULT_SONNET_MODEL=your-sonnet-deployment
ANTHROPIC_DEFAULT_HAIKU_MODEL=your-haiku-deployment
```

- The model values are the deployment names from your Foundry resource.
- To give a full address, replace `ANTHROPIC_FOUNDRY_RESOURCE` with `ANTHROPIC_FOUNDRY_BASE_URL`, for example `https://your-resource.services.ai.azure.com/anthropic`.
- To use a Microsoft Entra token, replace `ANTHROPIC_FOUNDRY_API_KEY` with `ANTHROPIC_FOUNDRY_AUTH_TOKEN`.
- An `az login` on the host has no effect in the container.

Start Claude with the file:

```bash
claude-box --env-file ~/.config/foundry.env --
```

Run `/status` in Claude to check the provider.

Other providers work the same way with their own variables. See the Claude Code documentation for [Microsoft Foundry](https://code.claude.com/docs/en/microsoft-foundry), [Amazon Bedrock](https://code.claude.com/docs/en/amazon-bedrock) and [Google Vertex AI](https://code.claude.com/docs/en/google-vertex-ai).

## Build the image

```bash
make build
```

This creates `claude-code:local` with the newest Claude Code version. The Makefile looks up the version with `npm`. If you do not have `npm`, or want a specific version, set it in `.env` next to the Makefile:

```dotenv
CLAUDE_VERSION=2.1.358
```

| Target | What it does |
| --- | --- |
| `make build` | Builds the image. Reuses earlier build steps, so tools that are already in the image keep their version. |
| `make rebuild` | Builds everything again and updates all tools to their latest version. Takes longer. |
| `make run` | Builds the image and starts Claude in the current directory. Uses the same state directory as `claude-box`. |
| `make clean` | Deletes the image. |

`IMAGE` and `TAG` change the image name. `make run` uses `.env` only for these build values. It does not pass API keys to the container, so log in interactively or use the aliases.

The other tools are installed in their latest version. To use a specific version, call Docker directly:

```bash
docker build -t claude-code:local \
  --build-arg CLAUDE_VERSION=2.1.358 \
  --build-arg PYTHON_VERSION=3.13 \
  --build-arg RTK_VERSION=1.3.0 \
  .
```

The available build arguments are `CLAUDE_VERSION`, `BUN_VERSION`, `PYTHON_VERSION`, `AGENTSHIELD_VERSION`, `RTK_VERSION`, `GRAPHIFY_EXTRAS`, `MOLI_VERSION`, `ANYDOC_VERSION` and `SKILLS_CLI_VERSION`. The default is `latest`, except for `PYTHON_VERSION` (3.12). `GRAPHIFY_EXTRAS` takes a list of extras, not a version.

## Security

The container limits what Claude can reach. It does not make every action safe.

- Claude can change and delete files in every mounted directory. Those changes stay on the host.
- Claude can read the credentials of the profile it runs with.
- The container has network access.
- Do not mount the Docker socket. It gives the container control over the host.
- Hooks and MCP servers in a project's `.claude` directory can run commands. Check them before you open a project you do not trust.
- Do not put API keys in the Dockerfile or in build arguments.

## Stronger isolation with gVisor

A normal container shares the kernel of your host. [gVisor](https://gvisor.dev/docs/) puts its own kernel in between, which makes it harder to break out of the container. It is optional.

gVisor does not limit what Claude can do inside the container. Claude can still change the mounted directories and use the network.

### Install gVisor

On Debian and Ubuntu, run this on the host:

```bash
curl -fsSL https://gvisor.dev/archive.key | sudo gpg --dearmor -o /usr/share/keyrings/gvisor-archive-keyring.gpg
echo "deb [arch=$(dpkg --print-architecture) signed-by=/usr/share/keyrings/gvisor-archive-keyring.gpg] https://storage.googleapis.com/gvisor/releases release main" | sudo tee /etc/apt/sources.list.d/gvisor.list
sudo apt-get update && sudo apt-get install -y runsc
```

The [installation guide](https://gvisor.dev/docs/user_guide/install/) covers other distributions.

The package adds the runtime `runsc` to Docker. Check that it works:

```bash
docker run --rm --runtime=runsc ubuntu dmesg
```

You should see the boot messages of gVisor. If Docker does not know the runtime, register it yourself. The restart can stop running containers:

```bash
sudo runsc install
sudo systemctl restart docker
```

### Use gVisor

The aliases check for `runsc` at every start and use it if it is there. To see which runtime your running containers use:

```bash
docker inspect -f '{{.Name}} {{.HostConfig.Runtime}}' $(docker ps -q)
```

To start once without gVisor:

```bash
DISABLE_GVISOR=1 claude-box
```

If you run the image without the aliases, add `--runtime=runsc` to `docker run`. `make run` does not use gVisor.

Work with many small files, such as `git status` in a large repository or installing packages, can be slower with gVisor.

### Extra security

The default settings of gVisor suit this container. For projects you do not trust, you can also turn off `directfs`.

By default, the gVisor sandbox opens files directly, which is fast. With `--directfs=false`, a separate process opens them and the sandbox runs with fewer privileges. An attacker who breaks out of gVisor's kernel can then do less. File access becomes slower, which you may notice with Git, builds and package installs.

The best way is a second runtime, here called `runsc-secure`. The normal `runsc` stays fast, and you choose the stricter one when you need it. Register it on the host. The restart can stop running containers:

```bash
sudo runsc install --runtime=runsc-secure -- --directfs=false
sudo systemctl restart docker
```

Use it for one session:

```bash
claude-box --runtime=runsc-secure --
```

For a shortcut, add an alias after the `source` line in your shell configuration. This one uses the login and settings of the `work` profile:

```bash
alias work-secure='DOCKER_EXTRA_ARGS="$DOCKER_EXTRA_ARGS --runtime=runsc-secure" work'
```

To use the stricter setting for every container that runs with `runsc`, change the normal runtime instead:

```bash
sudo runsc install -- --directfs=false
sudo systemctl restart docker
```

To undo that, run `sudo runsc install` and restart Docker again. The [gVisor filesystem documentation](https://gvisor.dev/docs/user_guide/filesystem/#directfs) has the details.

## Troubleshooting

### `directory not found: mcp`

A plain word after the command is read as a directory. Use `claude-box -- mcp list`.

### `refusing to mount ... (contains your home directory)`

You started the alias in your home directory or above it. Change to a project directory or name one: `claude-box ~/projects/my-app`.

### `Unable to find image 'claude-code:local'`

The local image does not exist. Run `make build`, or set `CLAUDE_IMAGE` to the published image before the `source` line.

### Claude asks for a login every time

The state directory is missing or not writable. Check who owns it:

```bash
ls -ld ~/.config/claude-box
```

If it belongs to root, Docker created it. Take it over:

```bash
sudo chown -R "$(id -u):$(id -g)" ~/.config/claude-box
```

### Claude uses the wrong account

A key file or an exported `ANTHROPIC_API_KEY` can replace your login. Check for key files with `ls -a ~/.config`, unset the variable, and run `/status` in Claude.

### Changes to the aliases have no effect

Open a new terminal. Shells that are already running keep the old version.
