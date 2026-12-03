#!/usr/bin/env python3
"""Applies the reader-styling edits to YOUR lib/ui/screens/settings_page.dart
(link-colour field in the theme editor, font-reset fields, AppColors fix).
Run from the project root. Safe to run twice; stops if an anchor is missing."""
from pathlib import Path
f = Path("lib/ui/screens/settings_page.dart")
s = f.read_text(encoding="utf-8")

def edit(old, new, label):
    global s
    if new in s:
        print("already applied:", label); return
    if s.count(old) != 1:
        raise SystemExit(f"anchor for '{label}' not found exactly once - edit by hand")
    s = s.replace(old, new); print("applied:", label)

edit("fontFamily: x.fontFamily == f['name'] ? 'Bookerly' : x.fontFamily));",
     "serifFont: x.serifFont == f['name'] ? 'Bookerly' : x.serifFont,\n"
     "                          sansFont: x.sansFont == f['name'] ? 'Roboto' : x.sansFont,\n"
     "                          monoFont: x.monoFont == f['name'] ? 'Courier New' : x.monoFont));", "font reset")
edit("    final bg = TextEditingController(text: existing?.background ?? '#FFFFFF');\n",
     "    final bg = TextEditingController(text: existing?.background ?? '#FFFFFF');\n"
     "    final link = TextEditingController(text: existing?.link ?? '');\n", "link controller")
edit("            TextField(controller: bg, decoration: const InputDecoration(labelText: 'Background (#RRGGBB)')),\n",
     "            TextField(controller: bg, decoration: const InputDecoration(labelText: 'Background (#RRGGBB)')),\n"
     "            const SizedBox(height: 8),\n"
     "            TextField(controller: link, decoration: const InputDecoration(labelText: 'Link color (#RRGGBB, optional)')),\n", "link field")
edit("toHex(parseHex(bg.text, fallback: Colors.white)), dark);",
     "toHex(parseHex(bg.text, fallback: Colors.white)), dark,\n"
     "                    link.text.trim().isEmpty ? '' : toHex(parseHex(link.text)));", "save link")
s = s.replace("AppColors.primary", "Theme.of(context).colorScheme.primary")
f.write_text(s, encoding="utf-8"); print("done")
