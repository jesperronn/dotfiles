#!/usr/bin/env bash
# Link ~/.claude/skills → ~/.agents/skills so Claude Code picks up shared skills

_target="$HOME/.claude/skills"
_source="$HOME/.agents/skills"

# The Claude desktop app may have created a real directory holding only its own
# synced/ folder. Move that into the shared directory (gitignored) to make room.
if [[ -d "$_target" && ! -L "$_target" && -d "$_target/synced" && ! -e "$_source/synced" ]] &&
  [[ -z "$(find "$_target" -mindepth 1 -maxdepth 1 ! -name synced ! -name .DS_Store)" ]]; then
  mv "$_target/synced" "$_source/synced" && rm -f "$_target/.DS_Store" && rmdir "$_target"
fi

if [[ -L "$_target" && "$(readlink "$_target")" == "$_source" ]]; then
  e_success "$HOME/.claude/skills already linked."
elif [[ -e "$_target" && ! -L "$_target" ]]; then
  e_error "$HOME/.claude/skills exists as a real directory — move or remove it first."
else
  mkdir -p "$HOME/.claude"
  ln -sfn "$_source" "$_target"
  e_success "Linked $HOME/.claude/skills → $HOME/.agents/skills"
fi

unset _target _source
