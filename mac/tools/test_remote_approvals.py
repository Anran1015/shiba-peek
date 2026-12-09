import importlib.util
import unittest
import uuid
from pathlib import Path

src = Path(__file__).resolve().parents[1] / 'Sources/ShibaPeek/remote_approvals.py'
spec = importlib.util.spec_from_file_location('observer', src)
observer = importlib.util.module_from_spec(spec)
spec.loader.exec_module(observer)


class RemoteStatusTests(unittest.TestCase):
    def test_only_live_approvals_and_exact_loaded_ids(self):
        a, b, foreign = [str(uuid.uuid4()) for _ in range(3)]
        states = {a: ['waitingOnApproval'], b: ['waitingOnUserInput']}
        requests = []

        class Server:
            def call(self, method, params):
                requests.append(method)
                if method == 'thread/loaded/list':
                    if params['cursor']:
                        return dict(data=[b], nextCursor=None)
                    return dict(data=[a], nextCursor='page2')
                assert method == 'thread/list' and params['useStateDbOnly'] and not params['archived']
                assert params['currentAccountOnly'] is True
                return dict(data=[dict(id=i, name='test', status=dict(type='active', activeFlags=states.get(i, ['waitingOnApproval'])))
                                  for i in [*params['includedThreadIds'], foreign]])

        server = Server()
        self.assertEqual(observer.pending_threads(server), [dict(id=a,name='test')])
        states[b] = ['waitingOnApproval']; self.assertEqual(len(observer.pending_threads(server)), 2)
        states[a] = []; self.assertEqual(observer.pending_threads(server), [dict(id=b,name='test')])
        states[b] = []; self.assertEqual(observer.pending_threads(server), [])
        self.assertEqual(set(requests), {'thread/loaded/list', 'thread/list'})

    def test_partial_snapshot_does_not_publish(self):
        class Incomplete:
            def call(self, method, params):
                return dict(data=[], nextCursor='same')
        with self.assertRaises(ValueError):
            observer.pending_threads(Incomplete())


if __name__ == '__main__':
    unittest.main()
