---
type: anti-pattern
title: "Anti-Pattern: eval Usage"
description: "The eval builtin re-parses its arguments as a shell command."
tags: [bash, security]
rules: [SH004]
status: stable
---
# Anti-Pattern: eval Usage

## The Problem

The eval builtin re-parses its arguments as a shell command.
User input or variable content can inject arbitrary commands.

## Bad

Handing eval a string that holds user input. A file name typed as
"report.txt; touch owned" ends the intended command at the semicolon, and
eval runs "touch owned" after it: the data became a second command.

## Good

```bash
# Build the arguments as an array, and run a fixed command on them
declare -a args=(-l -- "$user_input")
wc "${args[@]}"

# Use indirect variable references instead of eval
declare -n ref="$variable_name"
echo "$ref"
```

## Rule

**SH004** - eval found. Use arrays, indirect references, or `declare -n` instead.
