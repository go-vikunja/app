"""Export the demo seed for the screenshot build without contacting a server."""
import json
import sys
from pathlib import Path

sys.path.append(str(Path(__file__).resolve().parents[1]))
import seed_demo_data as seed


def localized(text):
    projects = [('inbox', '', None, None, False), *seed.PROJECTS]
    ids = {key: i for i, (key, *_) in enumerate(projects, 1)}
    labels = {key: dict(id=i, title=text[key], color=color)
              for i, (key, color) in enumerate(seed.LABELS, 1)}
    tasks = {}
    for i, (project, key, tags, _, fields) in enumerate(seed.TASKS, 1):
        task = dict(id=i, title=text[key], project=ids[project],
                    labels=[labels[tag] for tag in tags], **fields)
        if 'description' in task:
            task['description'] = seed.checklist(text[task['description']])
        tasks[key] = task
    return dict(name=text['name'], columns=text['columns'], work=ids[seed.BOARD_PROJECT],
                progress=seed.BOARD_IN_PROGRESS, tasks=tasks,
                projects=[dict(id=ids[key], title=text.get(key, 'Inbox'), color=color,
                               identifier=text.get(identifier, ''), parent=ids.get(parent, 0))
                          for key, color, identifier, parent, archived in projects if not archived])


if __name__ == '__main__':
    print(json.dumps({lang: localized(text) for lang, text in seed.TEXTS.items()}, separators=(',', ':')))
