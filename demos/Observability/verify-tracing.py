#!/usr/bin/env python3
"""Verify OTLP ingestion through the collector and trace retrieval from Tempo."""
import argparse
import json
import time
import urllib.error
import urllib.request
import uuid

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--collector', default='http://127.0.0.1:4318')
parser.add_argument('--tempo', default='http://127.0.0.1:3200')
args = parser.parse_args()
trace_id = uuid.uuid4().hex
now = time.time_ns()
payload = {'resourceSpans': [{
    'resource': {'attributes': [{'key': 'service.name', 'value': {'stringValue': 'FastFood.TracingSmoke'}}]},
    'scopeSpans': [{'scope': {'name': 'fastfood-training'}, 'spans': [{
        'traceId': trace_id, 'spanId': uuid.uuid4().hex[:16],
        'name': 'training-smoke', 'kind': 2,
        'startTimeUnixNano': str(now), 'endTimeUnixNano': str(now + 1000000),
        'attributes': [{'key': 'training.smoke', 'value': {'boolValue': True}}],
        'status': {'code': 1}
    }]}]
}]}
request = urllib.request.Request(args.collector.rstrip('/') + '/v1/traces',
                                 json.dumps(payload).encode(),
                                 {'Content-Type': 'application/json'})
with urllib.request.urlopen(request, timeout=10) as response:
    result = json.load(response)
    if int(result.get('partialSuccess', {}).get('rejectedSpans', 0)):
        raise SystemExit('Collector rejected the smoke-test span: ' + str(result))

endpoint = args.tempo.rstrip('/') + '/api/traces/' + trace_id
deadline = time.monotonic() + 60
while True:
    try:
        request = urllib.request.Request(endpoint, headers={'Accept': 'application/json'})
        with urllib.request.urlopen(request, timeout=5) as response:
            trace = json.load(response)
        if 'training-smoke' in json.dumps(trace):
            print('OTLP -> Collector -> Tempo verified. Trace ID: ' + trace_id)
            break
    except urllib.error.HTTPError as error:
        if error.code not in (404, 503):
            raise
    except urllib.error.URLError:
        pass
    if time.monotonic() >= deadline:
        raise SystemExit('Trace not found within 60 seconds; inspect collector and Tempo logs.')
    time.sleep(1)
