#!/usr/bin/env python3
"""Écrit Sources/SettingsIndex.swift : ce que la recherche des réglages sait trouver.

À relancer après avoir ajouté ou renommé un réglage : python3 Tools/settings-index.py
Avec --check : ne modifie rien, sort en erreur si l'index n'est plus à jour.
"""
import os, re, sys

root = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "Sources")
read = lambda name: open(os.path.join(root, name), encoding="utf-8").read().split("\n")
# Vue ou propriété qui contient les réglages → rubrique.
panes = ["general", "updates", "launcher", "clipboard", "keys", "cursor", "drawing", "effects", "notes", "dictation",
         "meetings", "tracking", "focus", "categories", "projects", "privacy"]
views = {"LibrariesSettings": "libraries", "AISettings": "ai", "ShortcutsEditor": "shortcuts", "WeatherSettings": "launcher",
         "LanguageSetting": "general", "LinkSettings": "general", "CaptionTranslationSetting": "effects", "ListeningSettings": "effects"}
inner = {"LanguageSetting": "Langue", "LinkSettings": "iPhone", "CaptionTranslationSetting": "Sous-titres en direct"}
control = re.compile(r'\b(?:Toggle|Picker|Button|LabeledContent|DatePicker|field)\((?:String\(localized: )?"((?:[^"\\]|\\.)+)"')
skip = {"Annuler", "Effacer", "Enregistrer", "Modifier", "Supprimer", "Importer", "Arrêter", "Rouvrir", "Ouvrir", "Rechercher…", "Changer…", "Tester", "Relancer maintenant", "Installer et relancer", "Tous les raccourcis…", "Modifier les raccourcis…", "Ouvrir les réglages du Mac"}
found = []

def scan(lines, pane, section=""):
    """Les contrôles d'une section attendent son ancre, posée juste après elle : .settingsAnchor("Titre").
    Ceux d'une sous-vue écrite après vont à la dernière section."""
    pending, last = [], section
    for line in lines:
        for label in control.findall(line):
            if "\\(" not in label and label not in skip and label not in pending: pending.append(label)
        anchor = re.search(r'\.settingsAnchor\("((?:[^"\\]|\\.)+)"\)', line)
        if anchor or line is lines[-1]:
            name = last = anchor.group(1) if anchor else last
            if pending and not name: sys.exit("section sans .settingsAnchor (%s) : %s" % (pane, pending))
            for label in pending:
                if (pane, name, label) not in found: found.append((pane, name, label))
            pending = []

window = read("SettingsWindow.swift")
def block(lines, start):
    depth, out = 0, []
    for line in lines[start:]:
        out.append(line)
        code = re.sub(r'"(?:[^"\\]|\\.)*"', '""', line)
        depth += code.count("{") - code.count("}")
        if depth <= 0 and "{" in "".join(out): break
    return out
for pane in panes:
    start = next(i for i, l in enumerate(window) if re.search(r"@ViewBuilder private var %s: some View \{" % pane, l))
    scan(block(window, start), pane)
for file in sorted(os.listdir(root)):
    if not file.endswith(".swift") or file == "SettingsIndex.swift": continue
    lines = read(file)
    for view, pane in views.items():
        for i, l in enumerate(lines):
            if re.search(r"struct %s: View \{" % view, l): scan(block(lines, i), pane, inner.get(view, ""))

# L'ancre de défilement est le titre de la section : il doit exister dans la page.
text = '''// Écrit par Tools/settings-index.py : ne pas modifier à la main.

extension SettingsSearch {
    /// Rubrique, titre de la section, nom du réglage (clés de traduction).
    static let options: [(pane: SettingsPane, section: String, label: String)] = [
''' + "".join('        (.%s, "%s", "%s"),\n' % o for o in found) + "    ]\n}\n"
path = os.path.join(root, "SettingsIndex.swift")
if "--check" in sys.argv:
    ok = os.path.exists(path) and open(path, encoding="utf-8").read() == text
    print("index à jour" if ok else "index des réglages à refaire : python3 Tools/settings-index.py"); sys.exit(0 if ok else 1)
open(path, "w", encoding="utf-8").write(text)
print(len(found), "réglages")
