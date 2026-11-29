#!/usr/bin/env python3
"""Rebuild local chart dependencies reproducibly, without contacting a chart repository."""
import gzip
import io
import tarfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]

def package(source, destination):
    data = io.BytesIO()
    with tarfile.open(fileobj=data, mode='w', format=tarfile.PAX_FORMAT) as archive:
        for file in sorted(source.rglob('*')):
            if not file.is_file() or file.name == '.DS_Store': continue
            info = tarfile.TarInfo(str(Path(source.name) / file.relative_to(source)))
            contents = file.read_bytes()
            info.size = len(contents); info.mode = 0o644; info.mtime = 0
            archive.addfile(info, io.BytesIO(contents))
    destination.parent.mkdir(parents=True, exist_ok=True)
    destination.write_bytes(gzip.compress(data.getvalue(), mtime=0))

def main():
    actors = ROOT/'src/services/order/OrderService.Actors/chart/orderserviceactors'
    order = ROOT/'src/services/order/OrderService/chart/orderservice'
    package(actors, order/'charts/orderserviceactors-0.2.1.tgz')
    umbrella = ROOT/'src/chart/fastfood'
    package(ROOT/'src/chart/daprenv', umbrella/'charts/daprenv-0.1.0.tgz')
    for source in sorted((ROOT/'src/services').glob('*/*/chart/*')):
        if source.is_dir() and source.name != 'orderserviceactors':
            package(source, umbrella/f'charts/{source.name}-0.2.1.tgz')

if __name__ == '__main__': main()
