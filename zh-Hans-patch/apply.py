#!/usr/bin/env python3
"""Openterface macOS 简体中文补丁包。

用法（在 Openterface_MacOS 仓库根目录执行）：
  python3 zh-Hans-patch/apply.py apply   # 注册 String Catalog、按规则改代码、由字典生成 .xcstrings
  python3 zh-Hans-patch/apply.py check   # 导出全部可本地化字符串，列出缺少中文的条目

可重复执行（幂等）。详见 zh-Hans-patch/README.md。
"""
import json
import os
import re
import subprocess
import sys
import tempfile
import xml.etree.ElementTree as ET

KIT = os.path.dirname(os.path.abspath(__file__))
ROOT = os.getcwd()
PBXPROJ = os.path.join(ROOT, 'openterface.xcodeproj', 'project.pbxproj')
LANG = 'zh-Hans'

# 新增到工程里的两个 String Catalog（ID 固定，保证幂等）
CATALOGS = [
    ('C10CA1E000000000000000A1', 'C10CA1E000000000000000B1', 'Localizable.xcstrings'),
    ('C10CA1E000000000000000A2', 'C10CA1E000000000000000B2', 'InfoPlist.xcstrings'),
]
ASSETS_BUILD = '53FBE7B22B3D66D6007785B0 /* Assets.xcassets in Resources */'
ASSETS_REF = '53FBE7B12B3D66D6007785B0 /* Assets.xcassets */'


def die(msg):
    print('错误：' + msg)
    sys.exit(1)


def load_json(name):
    with open(os.path.join(KIT, name), encoding='utf-8') as f:
        return json.load(f)


def register_catalogs():
    s = open(PBXPROJ, encoding='utf-8').read()
    if 'Localizable.xcstrings' in s:
        print('[工程] String Catalog 已注册，跳过')
    else:
        lines = s.split('\n')
        out = []
        for line in lines:
            out.append(line)
            st = line.strip()
            if st.startswith(ASSETS_BUILD + ' = {isa = PBXBuildFile'):
                for ref, bid, name in CATALOGS:
                    out.append(f'\t\t{bid} /* {name} in Resources */ = {{isa = PBXBuildFile; fileRef = {ref} /* {name} */; }};')
            elif st.startswith(ASSETS_REF + ' = {isa = PBXFileReference'):
                for ref, bid, name in CATALOGS:
                    out.append(f'\t\t{ref} /* {name} */ = {{isa = PBXFileReference; lastKnownFileType = text.json.xcstrings; path = {name}; sourceTree = "<group>"; }};')
            elif st == ASSETS_REF + ',':  # 主分组 children
                indent = line[:len(line) - len(line.lstrip())]
                for ref, bid, name in CATALOGS:
                    out.append(f'{indent}{ref} /* {name} */,')
            elif st == ASSETS_BUILD + ',':  # Resources 构建阶段
                indent = line[:len(line) - len(line.lstrip())]
                for ref, bid, name in CATALOGS:
                    out.append(f'{indent}{bid} /* {name} in Resources */,')
        new = '\n'.join(out)
        if new.count('Localizable.xcstrings') != 6:
            die('project.pbxproj 中找不到 Assets.xcassets 锚点，官方可能改了工程结构，需要手动注册 String Catalog')
        s = new
        print('[工程] 已注册 Localizable.xcstrings / InfoPlist.xcstrings')
    if f'"{LANG}",' not in s:
        anchor = '\t\t\t\ten,\n\t\t\t\tBase,\n'
        if s.count(anchor) != 1:
            die('project.pbxproj 中找不到 knownRegions 锚点')
        s = s.replace(anchor, anchor + f'\t\t\t\t"{LANG}",\n')
        print('[工程] knownRegions 已加入 zh-Hans')
    open(PBXPROJ, 'w', encoding='utf-8').write(s)


def apply_code_rules():
    rules = load_json('code-rules.json')['rules']
    applied = already = 0
    conflicts = []
    by_file = {}
    for r in rules:
        by_file.setdefault(r['file'], []).append(r)
    for rel, rs in by_file.items():
        path = os.path.join(ROOT, rel)
        if not os.path.exists(path):
            conflicts.extend((r, '文件不存在') for r in rs)
            continue
        lines = open(path, encoding='utf-8').read().split('\n')
        changed = False
        for r in rs:
            hit = False
            for i, line in enumerate(lines):
                if line.strip() == r['old']:
                    indent = line[:len(line) - len(line.lstrip())]
                    lines[i] = indent + r['new']
                    hit = changed = True
            if hit:
                applied += 1
            elif any(line.strip() == r['new'] for line in lines):
                already += 1
            else:
                conflicts.append((r, '原行已被官方修改或删除'))
        if changed:
            open(path, 'w', encoding='utf-8').write('\n'.join(lines))
    print(f'[代码] 规则 {len(rules)} 条：本次应用 {applied}，此前已应用 {already}，未命中 {len(conflicts)}')
    for r, why in conflicts:
        print(f'  未命中（{why}）：{r["file"]}\n    原行：{r["old"]}\n    目标：{r["new"]}')
    return conflicts


def catalog(entries):
    strings = {}
    for key in sorted(entries, key=lambda k: (k.lower(), k)):
        value = entries[key]
        item = {}
        if value:
            item['localizations'] = {LANG: {'stringUnit': {'state': 'translated', 'value': value}}}
        strings[key] = item
    return {'sourceLanguage': 'en', 'strings': strings, 'version': '1.0'}


def write_catalogs():
    d = load_json('zh-Hans.json')
    for name, entries in (('Localizable.xcstrings', d['Localizable']), ('InfoPlist.xcstrings', d['InfoPlist'])):
        path = os.path.join(ROOT, 'openterface', name)
        with open(path, 'w', encoding='utf-8') as f:
            json.dump(catalog(entries), f, ensure_ascii=False, indent=2, separators=(',', ' : '))
            f.write('\n')
        print(f'[语言包] 已生成 openterface/{name}（{len(entries)} 条）')


def check():
    d = load_json('zh-Hans.json')
    out = tempfile.mkdtemp(prefix='otzh-')
    print('[检查] xcodebuild -exportLocalizations（需编译一次，约数分钟）...')
    r = subprocess.run(['xcodebuild', '-exportLocalizations', '-project', 'openterface.xcodeproj',
                        '-localizationPath', out, '-exportLanguage', LANG,
                        'CODE_SIGNING_ALLOWED=NO', 'CODE_SIGN_IDENTITY='],
                       capture_output=True, text=True)
    write_catalogs()  # 导出会按 Xcode 格式回写 .xcstrings，这里恢复为补丁包的确定性产物
    if r.returncode != 0:
        print(r.stdout[-4000:], r.stderr[-4000:])
        die('导出失败，先修复编译错误')
    xliff = os.path.join(out, f'{LANG}.xcloc', 'Localized Contents', f'{LANG}.xliff')
    ns = {'x': 'urn:oasis:names:tc:xliff:document:1.2'}
    missing = {}
    for f in ET.parse(xliff).getroot().findall('x:file', ns):
        table = 'InfoPlist' if 'InfoPlist' in f.get('original') else 'Localizable'
        for u in f.findall('.//x:trans-unit', ns):
            key = u.get('id')
            src = u.find('x:source', ns)
            if src is None or not (src.text or '').strip() or not re.search(r'[A-Za-z]', re.sub(r'%(\d+\$)?[-+ #0]*\d*(\.\d+)?(ll|l|h)?[@dDiuUxXfFeEgGsc]', '', key)):
                continue  # 纯格式符/符号，无需翻译
            if not d[table].get(key):
                missing.setdefault(table, {})[key] = ''
    report = os.path.join(ROOT, 'zh-Hans-patch', 'untranslated.json')
    if missing:
        with open(report, 'w', encoding='utf-8') as fp:
            json.dump(missing, fp, ensure_ascii=False, indent=1)
        n = sum(len(v) for v in missing.values())
        print(f'[检查] 有 {n} 条缺少中文，已写入 zh-Hans-patch/untranslated.json；'
              '翻译后合并进 zh-Hans.json，再执行 apply')
        sys.exit(3)
    if os.path.exists(report):
        os.remove(report)
    print('[检查] 全部可本地化字符串均已有中文')


def main():
    if not os.path.exists(PBXPROJ):
        die('请在 Openterface_MacOS 仓库根目录执行')
    cmd = sys.argv[1] if len(sys.argv) > 1 else 'apply'
    if cmd == 'apply':
        register_catalogs()
        conflicts = apply_code_rules()
        write_catalogs()
        sys.exit(2 if conflicts else 0)
    elif cmd == 'check':
        check()
    else:
        die('未知命令：' + cmd)


if __name__ == '__main__':
    main()
