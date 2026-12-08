"""The Linear queue through its GraphQL API, with an API key from the environment.

Kept apart from `trackers.py` so that an install can leave it out: the Claude
directory's install does (CR-422), and a Linear queue there goes through the
Linear tools the user connected (`connectors/linear-mcp.yml`).
"""
from __future__ import annotations

import json
import os
import urllib.error
import urllib.request
from pathlib import Path

from .base import Refused
from .connectors import ConnectedQueue, Connector

LINEAR_URL = 'https://api.linear.app/graphql'


def _linear_comment(row: dict) -> dict:
    return {'author': (row.get('user') or {}).get('name', ''), 'body': row.get('body') or '',
            'created': row.get('createdAt', '')}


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
