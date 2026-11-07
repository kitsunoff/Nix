# AI Tools Configuration

Configuration for AI coding assistants: Claude Code, Qwen Code.

## Structure

```
dotfiles/
├── agents-claude/       # Claude Code agents
├── agents-qwen/         # Qwen Code agents
└── README.md
```

## Supported Tools

- **Claude Code** → `~/.claude/agents/`
- **Qwen Code** → `~/.qwen/agents/`

## How It Works

Each tool has its own agents directory to support tool-specific formats:

- **Separate directories** - no format conflicts
- **Tool-specific features** - use what each tool supports best
- **Simple management** - edit files directly, no conversion needed

## Usage

### Add a prompt

```bash
echo "Your prompt content" > dotfiles/prompts/my-prompt.md
```

### Add an agent

```bash
echo "Agent configuration" > dotfiles/agents-claude/my-agent.md
```

After adding files, run rebuild or files become available automatically (via symlinks).

## Benefits

✓ Single source of truth for all tools
✓ Version control with Git
✓ Automatic deployment
✓ Works on both macOS and NixOS

