#!/usr/bin/env python3
# Copyright (C) 2026 Xyragen
# SPDX-License-Identifier: GPL-3.0-or-later
"""Kconfig style configuration tool for XKD.

Syntax supported in Kconfig files: config, bool, int, string, default,
depends on, select, range, help, source, menu and mainmenu lines are ignored.
Expressions support &&, ||, !, =, !=, parentheses, y, n and numbers.

Commands:
  kconfig.py defconfig [file]   resolve a defconfig file and write outputs
  kconfig.py olddefconfig       keep values in build/.config, fill in new symbols
  kconfig.py menuconfig         prompt for each visible symbol, then write outputs

Outputs: build/.config, build/config.inc for NASM, build/config.mk for make.
Files are only rewritten when their content changes.
"""

import os
import re
import sys

BUILD = "build"
ROOT_KCONFIG = "Kconfig"
DEFAULT_DEFCONFIG = "configs/x86_64_defconfig"


class Symbol:
    def __init__(self, name):
        self.name = name
        self.type = "bool"
        self.prompt = ""
        self.default = None
        self.depends = None
        self.selects = []
        self.range = None
        self.help = ""


def parseKconfig(path, symbols):
    cur = None
    inHelp = False
    with open(path, "r", encoding="utf-8") as handle:
        for raw in handle:
            line = raw.rstrip("\n")
            stripped = line.strip()
            if inHelp:
                if stripped == "" or line.startswith((" ", "\t")):
                    if cur is not None:
                        cur.help += stripped + "\n"
                    continue
                inHelp = False
            if not stripped or stripped.startswith("#"):
                continue
            if stripped.startswith("source "):
                rel = stripped[len("source "):].strip().strip('"')
                parseKconfig(rel, symbols)
                continue
            if re.match(r"(mainmenu|menu|endmenu|comment)\b", stripped):
                continue
            match = re.match(r"config\s+(\w+)$", stripped)
            if match:
                cur = symbols.setdefault(match.group(1), Symbol(match.group(1)))
                continue
            if cur is None:
                continue
            match = re.match(r'(bool|int|string)(?:\s+"([^"]*)")?$', stripped)
            if match:
                cur.type = match.group(1)
                cur.prompt = match.group(2) or ""
                continue
            match = re.match(r"default\s+(.+)$", stripped)
            if match:
                cur.default = match.group(1).strip()
                continue
            match = re.match(r"depends on\s+(.+)$", stripped)
            if match:
                cur.depends = match.group(1).strip()
                continue
            match = re.match(r"select\s+(\w+)$", stripped)
            if match:
                cur.selects.append(match.group(1))
                continue
            match = re.match(r"range\s+(\d+)\s+(\d+)$", stripped)
            if match:
                cur.range = (int(match.group(1)), int(match.group(2)))
                continue
            if stripped == "help" or stripped.startswith("help "):
                inHelp = True
                continue


class Expr:
    TOKEN = re.compile(r"&&|\|\||!=|=|!|\(|\)|[A-Za-z_]\w*|\d+")

    def __init__(self, text, values):
        self.tokens = self.TOKEN.findall(text or "y")
        self.pos = 0
        self.values = values

    def peek(self):
        if self.pos < len(self.tokens):
            return self.tokens[self.pos]
        return None

    def next(self):
        token = self.peek()
        self.pos += 1
        return token

    def atom(self, token):
        if token is None:
            return ""
        if token in ("y", "n"):
            return token
        if token[0].isalpha() or token[0] == "_":
            return self.values.get(token, "n")
        return token

    def truth(self, token):
        if token is None:
            return False
        value = self.atom(token)
        if value in ("y", "n"):
            return value == "y"
        if re.fullmatch(r"-?\d+", value or ""):
            return int(value) != 0
        return bool(value)

    def primary(self):
        token = self.next()
        if token == "(":
            value = self.parseOr()
            self.next()
            return value
        if self.peek() in ("=", "!="):
            op = self.next()
            rhs = self.next()
            left = self.atom(token)
            right = self.atom(rhs)
            if re.fullmatch(r"-?\d+", left) and re.fullmatch(r"-?\d+", right):
                left, right = int(left), int(right)
            if op == "=":
                return left == right
            return left != right
        return self.truth(token)

    def parseNot(self):
        if self.peek() == "!":
            self.next()
            return not self.parseNot()
        return self.primary()

    def parseAnd(self):
        value = self.parseNot()
        while self.peek() == "&&":
            self.next()
            other = self.parseNot()
            value = value and other
        return value

    def parseOr(self):
        value = self.parseAnd()
        while self.peek() == "||":
            self.next()
            other = self.parseAnd()
            value = value or other
        return value

    def eval(self):
        return self.parseOr()


def zeroValue(sym):
    if sym.type == "bool":
        return "n"
    if sym.type == "int":
        return "0"
    return ""


def intDefault(sym, values):
    if sym.default is None:
        return "0"
    text = sym.default.strip().strip('"')
    if text in values:
        text = values[text]
    if not re.fullmatch(r"-?\d+", text or ""):
        return "0"
    return text


def stringDefault(sym):
    if sym.default is None:
        return ""
    text = sym.default.strip()
    if len(text) >= 2 and text[0] == '"' and text[-1] == '"':
        return text[1:-1]
    return text


def resolve(symbols, saved):
    values = {name: zeroValue(sym) for name, sym in symbols.items()}
    for _ in range(32):
        forced = set()
        newValues = {}
        for name, sym in symbols.items():
            depsOk = True
            if sym.depends:
                depsOk = Expr(sym.depends, values).eval()
            if sym.type == "bool":
                if name in forced:
                    value = "y"
                elif not depsOk:
                    value = "n"
                elif name in saved and saved[name] in ("y", "n"):
                    value = saved[name]
                elif sym.default is not None:
                    value = "y" if Expr(sym.default, values).eval() else "n"
                else:
                    value = "n"
            elif sym.type == "int":
                if not depsOk:
                    value = "0"
                else:
                    text = saved.get(name, "")
                    if not re.fullmatch(r"-?\d+", text or ""):
                        text = intDefault(sym, values)
                    number = int(text)
                    if sym.range is not None:
                        number = min(sym.range[1], max(sym.range[0], number))
                    value = str(number)
            else:
                if not depsOk:
                    value = ""
                elif name in saved:
                    value = saved[name]
                else:
                    value = stringDefault(sym)
            newValues[name] = value
        for name, sym in symbols.items():
            if sym.type == "bool" and newValues.get(name) == "y":
                depsOk = True
                if sym.depends:
                    depsOk = Expr(sym.depends, newValues).eval()
                if depsOk:
                    for target in sym.selects:
                        if target in symbols and symbols[target].type == "bool":
                            forced.add(target)
        for target in forced:
            newValues[target] = "y"
        if newValues == values:
            return values
        values = newValues
    return values


def loadConfig(path):
    saved = {}
    if not os.path.exists(path):
        return saved
    with open(path, "r", encoding="utf-8") as handle:
        for raw in handle:
            line = raw.strip()
            match = re.match(r"CONFIG_(\w+)=(.*)$", line)
            if match:
                value = match.group(2).strip()
                if len(value) >= 2 and value[0] == '"' and value[-1] == '"':
                    value = value[1:-1]
                saved[match.group(1)] = value
                continue
            match = re.match(r"# CONFIG_(\w+) is not set$", line)
            if match:
                saved[match.group(1)] = "n"
    return saved


def writeIfChanged(path, content):
    try:
        with open(path, "r", encoding="utf-8") as handle:
            if handle.read() == content:
                return
    except FileNotFoundError:
        pass
    with open(path, "w", encoding="utf-8") as handle:
        handle.write(content)


def writeConfig(path, symbols, values):
    lines = ["# Generated by tools/kconfig.py. Edit through menuconfig or defconfig.", ""]
    for name, sym in symbols.items():
        value = values[name]
        if sym.type == "bool":
            if value == "y":
                lines.append(f"CONFIG_{name}=y")
            else:
                lines.append(f"# CONFIG_{name} is not set")
        elif sym.type == "int":
            lines.append(f"CONFIG_{name}={value}")
        else:
            lines.append(f'CONFIG_{name}="{value}"')
    writeIfChanged(path, "\n".join(lines) + "\n")


def writeInc(path, symbols, values):
    lines = ["; Generated by tools/kconfig.py. Do not edit.", "%ifndef CONFIG_INC", "%define CONFIG_INC", ""]
    for name, sym in symbols.items():
        value = values[name]
        if sym.type == "bool":
            lines.append(f"%define CONFIG_{name} {1 if value == 'y' else 0}")
        elif sym.type == "int":
            lines.append(f"%define CONFIG_{name} {value}")
    lines.extend(["", "%endif", ""])
    writeIfChanged(path, "\n".join(lines))


def writeMk(path, symbols, values):
    lines = ["# Generated by tools/kconfig.py. Do not edit."]
    for name, sym in symbols.items():
        value = values[name]
        if sym.type == "string":
            lines.append(f'CONFIG_{name} := "{value}"')
        else:
            lines.append(f"CONFIG_{name} := {value}")
    writeIfChanged(path, "\n".join(lines) + "\n")


def menuconfig(symbols, values):
    saved = dict(values)
    print("XKD configuration. Enter keeps a value, ? shows help.")
    for name, sym in symbols.items():
        depsOk = True
        if sym.depends:
            depsOk = Expr(sym.depends, values).eval()
        if not depsOk or not sym.prompt:
            continue
        label = f"CONFIG_{name}: {sym.prompt}"
        while True:
            current = values[name]
            if sym.type == "bool":
                prompt = f"{label} [{'y' if current == 'y' else 'n'}] (y/n/?) "
            else:
                prompt = f"{label} ({current}) (value/?) "
            try:
                answer = input(prompt).strip()
            except EOFError:
                answer = ""
            if answer == "":
                break
            if answer == "?":
                text = (sym.help or sym.prompt).strip().replace("\n", "\n  ")
                print("  " + text)
                continue
            if sym.type == "bool":
                if answer.lower() in ("y", "n"):
                    saved[name] = answer.lower()
                    values[name] = answer.lower()
                    break
                print("  enter y or n")
            elif sym.type == "int":
                if re.fullmatch(r"-?\d+", answer):
                    number = int(answer)
                    if sym.range is not None:
                        number = min(sym.range[1], max(sym.range[0], number))
                    saved[name] = str(number)
                    values[name] = str(number)
                    break
                print("  enter a number")
            else:
                saved[name] = answer
                values[name] = answer
                break
    return resolve(symbols, saved)


def main():
    if len(sys.argv) < 2:
        print("usage: kconfig.py defconfig [file] | olddefconfig | menuconfig")
        return 2
    symbols = {}
    parseKconfig(ROOT_KCONFIG, symbols)
    command = sys.argv[1]
    configPath = os.path.join(BUILD, ".config")
    os.makedirs(BUILD, exist_ok=True)
    if command == "defconfig":
        source = sys.argv[2] if len(sys.argv) > 2 else DEFAULT_DEFCONFIG
        values = resolve(symbols, loadConfig(source))
    elif command == "olddefconfig":
        values = resolve(symbols, loadConfig(configPath))
    elif command == "menuconfig":
        values = menuconfig(symbols, resolve(symbols, loadConfig(configPath)))
    else:
        print(f"unknown command: {command}")
        return 2
    writeConfig(configPath, symbols, values)
    writeInc(os.path.join(BUILD, "config.inc"), symbols, values)
    writeMk(os.path.join(BUILD, "config.mk"), symbols, values)
    for name in symbols:
        if values[name] == "y":
            print(f"  CONFIG_{name}=y")
        elif symbols[name].type == "int":
            print(f"  CONFIG_{name}={values[name]}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
