"""The script connectors' queue classes: a manifest names one of these, and nothing else.

Each class answers the queue port (`operator`, `list_open`, `fetch`, `comment`,
`add_label`, `remove_label`, `ensure_labels`) with the normalised issue shape
`adapters.py` describes. Its link lines come from its manifest.
"""
from __future__ import annotations

import json
import os
import urllib.error
import urllib.request
from pathlib import Path

from .base import Refused, run, run_with_input
from .connectors import ConnectedQueue, Connector

LINEAR_URL = 'https://api.linear.app/graphql'


def _github_comment(row: dict) -> dict:
    return {'author': (row.get('author') or {}).get('login', ''), 'body': row.get('body') or '',
            'created': row.get('createdAt', '')}


def _linear_comment(row: dict) -> dict:
    return {'author': (row.get('user') or {}).get('name', ''), 'body': row.get('body') or '',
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


class LinearQueue(ConnectedQueue):
    """Linear through its GraphQL API, with LINEAR_API_KEY in the environment."""

    def __init__(self, repo: Path, connector: Connector, settings: dict) -> None:
        super().__init__(repo, connector, settings)
        self.team = settings.get('team', '')
        self.key = os.environ.get('LINEAR_API_KEY', '')
        self.url = os.environ.get('CRAFTSMAN_FACTORY_LINEAR_URL', LINEAR_URL)
        if not self.key:
            raise Refused('the Linear queue needs LINEAR_API_KEY in the environment, '
                          'or `queue.linear.transport: "mcp"` in the factory config')

    def _query(self, query: str, variables: dict) -> dict:
        request = urllib.request.Request(
            self.url, data=json.dumps({'query': query, 'variables': variables}).encode(),
            headers={'Content-Type': 'application/json', 'Authorization': self.key})
        try:
            with urllib.request.urlopen(request, timeout=30) as response:
                answer = json.loads(response.read())
        except (urllib.error.URLError, ValueError) as error:
            raise Refused(f'Linear did not answer: {error}') from error
        if answer.get('errors'):
            raise Refused('Linear refused the request: '
                          + '; '.join(problem.get('message', '') for problem in answer['errors']))
        return answer.get('data') or {}

    def operator(self) -> str:
        return (self._query('query { viewer { name } }', {}).get('viewer') or {}).get('name', '')

    def list_open(self, label: str) -> list[dict]:
        issue_filter = {'labels': {'name': {'eq': label}}, 'state': {'type': {'nin': ['completed', 'canceled']}}}
        if self.team:
            issue_filter['team'] = {'key': {'eq': self.team}}
        data = self._query('query($filter: IssueFilter) { issues(filter: $filter, first: 100) '
                           '{ nodes { identifier title } } }', {'filter': issue_filter})
        return [{'ref': node['identifier'], 'title': node['title']} for node in data['issues']['nodes']]

    def _node(self, ref: str) -> dict:
        data = self._query(
            'query($id: String!) { issue(id: $id) { id identifier title description url '
            'state { type } creator { name } labels { nodes { id name } } '
            'comments { nodes { body createdAt user { name } } } } }', {'id': ref})
        if not data.get('issue'):
            raise Refused(f'Linear has no issue {ref}')
        return data['issue']

    def fetch(self, ref: str) -> dict:
        node = self._node(ref)
        closed = (node.get('state') or {}).get('type') in ('completed', 'canceled')
        return {
            'ref': node['identifier'], 'title': node['title'], 'body': node.get('description') or '',
            'author': (node.get('creator') or {}).get('name', ''), 'url': node.get('url', ''),
            'state': 'closed' if closed else 'open',
            'labels': [label['name'] for label in node['labels']['nodes']],
            'comments': [_linear_comment(comment) for comment in node['comments']['nodes']],
        }

    def comment(self, ref: str, body: str) -> None:
        self._query('mutation($input: CommentCreateInput!) { commentCreate(input: $input) { success } }',
                    {'input': {'issueId': self._node(ref)['id'], 'body': body}})

    def _label_id(self, label: str) -> str:
        nodes = self._query('query($name: String!) { issueLabels(filter: {name: {eq: $name}}) { nodes { id } } }',
                            {'name': label})['issueLabels']['nodes']
        if not nodes:
            raise Refused(f'Linear has no label named {label!r}: create it in the workspace first')
        return nodes[0]['id']

    def add_label(self, ref: str, label: str) -> None:
        self._query('mutation($id: String!, $label: String!) { issueAddLabel(id: $id, labelId: $label) { success } }',
                    {'id': self._node(ref)['id'], 'label': self._label_id(label)})

    def remove_label(self, ref: str, label: str) -> None:
        node = self._node(ref)
        held = [entry['id'] for entry in node['labels']['nodes'] if entry['name'] == label]
        if not held:
            return
        self._query('mutation($id: String!, $label: String!) '
                    '{ issueRemoveLabel(id: $id, labelId: $label) { success } }',
                    {'id': node['id'], 'label': held[0]})

    def ensure_labels(self, labels: list[str]) -> None:
        for label in labels:
            self._label_id(label)
