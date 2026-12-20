import hashlib,json,pathlib,subprocess,sys,tempfile
root=pathlib.Path(sys.argv[1]).resolve(); cli=pathlib.Path(sys.argv[2]).resolve(); output=pathlib.Path(sys.argv[3]).resolve()
cases=json.loads((root/'Examples/Verification/FiniteGraph/cases.json').read_text())['cases']
with output.open('w') as stream:
    for case in cases:
        cid=case['id']
        with tempfile.TemporaryDirectory() as temp:
            target=pathlib.Path(temp)/'export'
            subprocess.run([str(cli),'oracle','export','--case',cid,'--output',str(target)],cwd=root/'Examples',check=True,capture_output=True,timeout=120)
            result={str(p.relative_to(target)):hashlib.sha256(p.read_bytes()).hexdigest() for p in sorted(target.rglob('*')) if p.is_file()}
            assert result, cid
            stream.write(json.dumps({'id':cid,'files':result},sort_keys=True)+'\n')
            stream.flush()
