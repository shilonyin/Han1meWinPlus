# -*- coding: utf-8 -*-
"""给三语言 arb 与四个本地化 dart 文件同步追加一组键。

本仓库禁止运行 `flutter gen-l10n`（见 CONTRIBUTING.md），本地化文案要手改：
  lib/l10n/app_zh.arb / app_zh_TW.arb / app_en.arb
  lib/l10n/app_localizations.dart（抽象 getter）
  lib/l10n/app_localizations_zh.dart（简体 + 繁体两个类，各一份实现）
  lib/l10n/app_localizations_en.dart

手改容易出两类错：简繁写反、同一个 getter 加两遍。这个脚本按「类的范围」定位，
在正确的类里插入，并在插入前检查是否已存在。

用法（在仓库根目录）：
    python tools/l10n/add_keys.py keys.json
keys.json 是一个列表，每项：
    {"key": "...", "zh": "...", "tw": "...", "en": "...", "type": "String" | "int", "desc": "..."}
type 省略时为普通字符串 getter；给 "int" 时生成带一个 Object 参数的方法
（占位符名固定为 value，调用处用 l10n.key(value)）。
"""
import io
import json
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
L10N = os.path.join(ROOT, "lib", "l10n")

ABSTRACT = os.path.join(L10N, "app_localizations.dart")
ZH_IMPL = os.path.join(L10N, "app_localizations_zh.dart")
EN_IMPL = os.path.join(L10N, "app_localizations_en.dart")
ARBS = {
    "zh": os.path.join(L10N, "app_zh.arb"),
    "tw": os.path.join(L10N, "app_zh_TW.arb"),
    "en": os.path.join(L10N, "app_en.arb"),
}


def read(path):
    return io.open(path, encoding="utf-8").read()


def write(path, text):
    io.open(path, "w", encoding="utf-8", newline="").write(text)


def dart_string(value):
    """把文案转成 Dart 单引号字符串字面量。"""
    return "'" + value.replace("\\", "\\\\").replace("'", "\\'").replace("\n", "\\n") + "'"


def add_arb(keys):
    for lang, path in ARBS.items():
        text = read(path)
        data = json.loads(text)
        existing = [k["key"] for k in keys if k["key"] in data]
        if existing:
            raise SystemExit("%s 里已存在这些键：%s" % (os.path.basename(path), existing))
        lines = []
        for k in keys:
            lines.append('  "%s": %s,' % (k["key"], json.dumps(k[lang], ensure_ascii=False)))
            params = k.get("params") or []
            if params and True:
                ph = ", ".join('"%s": {"type": "String"}' % x for x in params)
                lines.append('  "@%s": {"placeholders": {%s}},' % (k["key"], ph))
            elif k.get("type") == "int":
                lines.append('  "@%s": {"placeholders": {"value": {"type": "int"}}},' % k["key"])
            elif k.get("type") == "String":
                lines.append('  "@%s": {"placeholders": {"value": {"type": "String"}}},' % k["key"])
        block = "\n".join(lines)
        # 每一行都带尾逗号，拼到 } 前会让 JSON 非法（尾逗号）。去掉最后一行的逗号。
        if block.endswith(","):
            block = block[:-1]
        # 在最后一个 } 之前插入；原来的最后一行要补上逗号
        stripped = text.rstrip()
        assert stripped.endswith("}"), path
        head = stripped[:-1].rstrip()
        if not head.endswith(","):
            head += ","
        write(path, head + "\n" + block + "\n}\n")
        # 写完立刻回读校验：arb 坏了会让本地化整体失效，而且 flutter 不一定报得清楚
        json.loads(read(path))
        print("arb  %-14s +%d" % (os.path.basename(path), len(keys)))


def add_abstract(keys):
    text = read(ABSTRACT)
    for k in keys:
        if re.search(r"\b%s\b" % re.escape(k["key"]), text):
            raise SystemExit("抽象类里已存在 %s" % k["key"])
    lines = []
    for k in keys:
        lines.append("")
        lines.append("  /// %s" % k.get("desc") or "No description provided for @%s." % k["key"])
        lines.append("  ///")
        lines.append("  /// In en, this message translates to:")
        lines.append("  /// **%s**" % k["en"])
        params = k.get("params") or []
        if params:
            lines.append("  String %s(%s);" % (k["key"], ", ".join("Object %s" % x for x in params)))
        elif k.get("type") in ("int", "String"):
            lines.append("  String %s(Object value);" % k["key"])
        else:
            lines.append("  String get %s;" % k["key"])
    block = "\n".join(lines)
    # 在抽象类（文件里第一个 class）的收尾 } 之前插入
    start = text.index("class AppLocalizations {")
    end = text.index("\n}", start)
    write(ABSTRACT, text[:end] + "\n" + block + text[end:])
    print("dart %-14s +%d" % (os.path.basename(ABSTRACT), len(keys)))


def _impl_block(keys, lang):
    lines = []
    for k in keys:
        lines.append("")
        lines.append("  @override")
        params = k.get("params") or []
        if params:
            body = k[lang]
            for x in params:
                body = body.replace("{%s}" % x, "$%s" % x)
            lines.append("  String %s(%s) {" % (k["key"], ", ".join("Object %s" % x for x in params)))
            lines.append("    return %s;" % dart_string(body))
            lines.append("  }")
        elif k.get("type") in ("int", "String"):
            body = k[lang].replace("{value}", "$value")
            lines.append("  String %s(Object value) {" % k["key"])
            lines.append("    return %s;" % dart_string(body))
            lines.append("  }")
        else:
            lines.append("  String get %s => %s;" % (k["key"], dart_string(k[lang])))
    return "\n".join(lines)


def add_impl(path, class_langs, keys):
    """class_langs：[(类名, 语言)]，按出现顺序，逐个在该类的收尾 } 前插入。"""
    text = read(path)
    for k in keys:
        if re.search(r"String (?:get )?%s\b" % re.escape(k["key"]), text):
            raise SystemExit("%s 里已存在 %s" % (os.path.basename(path), k["key"]))
    # 从后往前插，避免前面的插入改变后面的位置
    spans = []
    for cls, lang in class_langs:
        start = text.index("class %s " % cls)
        end = text.index("\n}", start)
        spans.append((end, lang))
    for end, lang in sorted(spans, reverse=True):
        text = text[:end] + "\n" + _impl_block(keys, lang) + text[end:]
    write(path, text)
    print("dart %-14s +%d × %d 个类" % (os.path.basename(path), len(keys), len(class_langs)))


def main():
    if len(sys.argv) != 2:
        raise SystemExit(__doc__)
    keys = json.load(io.open(sys.argv[1], encoding="utf-8"))
    for k in keys:
        for field in ("key", "zh", "tw", "en"):
            if field not in k:
                raise SystemExit("缺少字段 %s：%s" % (field, k))
        if "{value}" in k["zh"] and k.get("type") not in ("int", "String", None):
            raise SystemExit("%s 的文案含 {value}，但 type 不是 int 或 String" % k["key"])
        for x in (k.get("params") or []):
            if "{%s}" % x not in k["zh"]:
                raise SystemExit("%s 声明了参数 %s，但中文文案里没有 {%s}" % (k["key"], x, x))
    add_arb(keys)
    add_abstract(keys)
    add_impl(ZH_IMPL, [("AppLocalizationsZh", "zh"), ("AppLocalizationsZhTw", "tw")], keys)
    add_impl(EN_IMPL, [("AppLocalizationsEn", "en")], keys)
    print("完成：%d 个键" % len(keys))


if __name__ == "__main__":
    main()
