#!/bin/zsh
# Adds Openterface as the MCP server "Openterface_KVM" to the AI clients found on this Mac
# and installs the matching skill. Safe to run again. Shown in Finder by Settings > MCP Server.
here=${0:A:h}
app=${here:h:h}/MacOS/openterface
name=Openterface_KVM
path+=(~/.local/bin /opt/homebrew/bin /usr/local/bin /Applications/ChatGPT.app/Contents/Resources/codex-cli/bin)

if (( $+commands[claude] )); then
    claude mcp remove --scope user $name &>/dev/null
    claude mcp add --scope user $name -- "$app" --mcp-stdio >/dev/null && echo "Claude Code: connected"
fi

if (( $+commands[codex] )); then
    codex mcp add $name -- "$app" --mcp-stdio >/dev/null && echo "Codex: connected"
fi

desktop=~/Library/Application\ Support/Claude
if [[ -d $desktop ]]; then
    osascript -l JavaScript - "$desktop/claude_desktop_config.json" "$app" $name <<'JS' && echo "Claude Desktop: connected (restart it to load the tools)"
function run([path, app, name]) {
    const text = $.NSString.stringWithContentsOfFileEncodingError(path, $.NSUTF8StringEncoding, null).js
    const config = text ? JSON.parse(text) : {}
    config.mcpServers = { ...config.mcpServers, [name]: { command: app, args: ["--mcp-stdio"] } }
    if (!$(JSON.stringify(config, null, 2)).writeToFileAtomicallyEncodingError(path, true, $.NSUTF8StringEncoding, null)) {
        throw new Error("cannot write " + path)
    }
}
JS
fi

for home in ~/.claude ~/.codex; do
    [[ -d $home ]] && mkdir -p $home/skills && cp -R "$here/openterface-kvm" $home/skills/ && echo "Skill installed: $home/skills/openterface-kvm"
done
