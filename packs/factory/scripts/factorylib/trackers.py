"""The script connectors' queue classes: a manifest names one of these, and nothing else.

Each class answers the queue port (`operator`, `list_open`, `fetch`, `comment`,
`add_label`, `remove_label`, `ensure_labels`) with the normalised issue shape
`adapters.py` describes. Its link lines come from its manifest.
"""
from __future__ import annotations

import json

from .base import run, run_with_input
from .connectors import ConnectedQueue


def _github_comment(row: dict) -> dict:
    return {'author': (row.get('author') or {}).get('login', ''), 'body': row.get('body') or '',
            'created': row.get('createdAt', '')}


class GithubQueue(ConnectedQueue):
    """GitHub Issues through the `gh` CLI."""

    def _gh(self, *arguments: str) -> str:
        return run(['gh', *arguments], cwd=self.repo).stdout

    def operator(self) -> str:
        return self._gh('api', 'user', '--jq', '.login').strip()

    def list_open(self, label: str) -> list[dict]:
        rows = json.loads(self._gh('issue', 'list', '--label', label, '--state', 'open',
                                   '--limit', '100', '--json', 'number,title'))
        return [{'ref': str(row['number']), 'title': row['title']} for row in rows]

    def fetch(self, ref: str) -> dict:
        row = json.loads(self._gh('issue', 'view', ref, '--json', 'number,title,body,author,url,labels,comments,state'))
        return {
            'ref': str(row['number']), 'title': row['title'], 'body': row.get('body') or '',
            'author': (row.get('author') or {}).get('login', ''), 'url': row.get('url', ''),
            'state': (row.get('state') or '').lower(),
            'labels': [label['name'] for label in row.get('labels', [])],
            'comments': [_github_comment(comment) for comment in row.get('comments', [])],
        }

    def comment(self, ref: str, body: str) -> None:
        run_with_input(['gh', 'issue', 'comment', ref, '--body-file', '-'], self.repo, body)

    def add_label(self, ref: str, label: str) -> None:
        self._gh('issue', 'edit', ref, '--add-label', label)

    def remove_label(self, ref: str, label: str) -> None:
        run(['gh', 'issue', 'edit', ref, '--remove-label', label], cwd=self.repo, check=False)

    def ensure_labels(self, labels: list[str]) -> None:
        for label in labels:
            run(['gh', 'label', 'create', label, '--force', '--description', 'Managed by the craftsman factory'],
                cwd=self.repo)
