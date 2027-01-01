#!/usr/bin/env python3
"""检查界面文字有没有漏译。在项目根目录运行：python3 scripts/check_strings.py

1. tr("…") 和枚举 rawValue 里的中文，在 Localizable.xcstrings 里三种语言都要有，占位符要一致
2. Sources/App 里不该有没包 tr 的中文
"""
import glob, json, re, sys

CJK = re.compile(r'[\u3000-\u303f\u4e00-\u9fff\uff00-\uffef]')
SPEC = re.compile(r'%(?:\d+\$)?(@|lld)')
LANGUAGES = ['en', 'zh-Hans', 'zh-Hant']
# 演示数据，以及按语言写死的日期和数字单位。
SKIPPED = ('Demo.swift', 'Theme.swift')


def literals(s):
    """源码里最外层的字符串字面量，跳过注释，支持嵌套插值。返回 (起, 止, 插值替换成 % 的内容)。"""
    def string(i):
        hashes = 0
        while s[i] == '#':
            hashes, i = hashes + 1, i + 1
        quote = '"""' if s.startswith('"""', i) else '"'
        i += len(quote)
        end, escape, text = quote + '#' * hashes, '\\' + '#' * hashes, ''
        while not s.startswith(end, i):
            if not s.startswith(escape, i):
                text, i = text + s[i], i + 1
                continue
            i += len(escape)
            if s[i] != '(':
                text, i = text + s[i], i + 1
                continue
            depth, i, text = 1, i + 1, text + '%'
            while depth:
                if s[i] == '"':
                    i = string(i)[0]
                    continue
                depth += (s[i] == '(') - (s[i] == ')')
                i += 1
        return i + len(end), text

    i = 0
    while i < len(s):
        if s.startswith('//', i):
            i = (s.find('\n', i) + 1) or len(s)
        elif s.startswith('/*', i):
            i = s.index('*/', i) + 2
        elif s[i] == '"' or re.match(r'#+"', s[i:i + 9]):
            end, text = string(i)
            yield i, end, text
            i = end
        else:
            i += 1


def main():
    strings = json.load(open('Sources/Localizable.xcstrings', encoding='utf-8'))['strings']
    known = {SPEC.sub('%', k): k for k in strings}
    problems, used = [], set()

    for path in sorted(glob.glob('Sources/*/*.swift')):
        s = open(path, encoding='utf-8').read()
        titled = 'tr(key: rawValue)' in s
        for start, end, text in literals(s):
            if not CJK.search(text):
                continue
            where = f'{path}:{s.count(chr(10), 0, start) + 1}'
            line = s[s.rfind('\n', 0, start) + 1:s.find('\n', end)]
            raw = titled and re.match(r'\s*case \w+ = "', line)
            if raw or s[max(0, start - 3):start] == 'tr(':
                used.add(text)
                if text not in known:
                    problems.append(f'{where} 没有译文：{text}')
            elif '/App/' in path and not path.endswith(SKIPPED) and '+-−－' not in text:
                problems.append(f'{where} 没有包 tr：{text}')

    for key, item in strings.items():
        for language in LANGUAGES:
            entry = item['localizations'].get(language, {})
            units = [entry] if 'stringUnit' in entry else list(entry.get('variations', {}).get('plural', {}).values())
            values = [u['stringUnit']['value'] for u in units]
            if not values or any(sorted(SPEC.findall(v)) != sorted(SPEC.findall(key)) for v in values):
                problems.append(f'{language} 缺译文或占位符不一致：{key}')

    print('\n'.join(problems) or f'没有问题，共 {len(strings)} 条')
    unused = [k for p, k in known.items() if p not in used]
    if unused:
        print('可能没用到：' + ' | '.join(unused))
    sys.exit(bool(problems))


main()
