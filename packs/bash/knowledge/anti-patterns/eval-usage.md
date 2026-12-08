---
type: anti-pattern
title: "Anti-Pattern: eval Usage"
description: "`eval` re-parses its arguments as a shell command."
tags: [bash, security]
rules: [SH004]
status: stable
---
# Anti-Pattern: eval Usage

## The Problem

`eval` re-parses its arguments as a shell command.
User input or variable content can inject arbitrary commands.

## Bad

Handing `eval` a string that holds user input. With the input
`file.txt; touch owned`, an `eval` of `cat` followed by that input prints
`file.txt`, then runs `touch owned`: the semicolon in the data became a
second command.

## Good

```bash
# Use arrays for dynamic commands
declare -a command_parts=("cat" "$user_input")
"${command_parts[@]}"

# Use indirect variable references instead of eval
declare -n ref="$variable_name"
echo "$ref"
```

## Rule

**SH004** - `eval` found. Use arrays, indirect references, or `declare -n` instead.
