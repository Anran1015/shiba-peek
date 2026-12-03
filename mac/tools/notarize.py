#!/usr/bin/env python3
"""Sign a copy of the Mac app, notarize it, and emit the verified public download."""
import argparse
import json
from pathlib import Path
import plistlib
import subprocess
import tempfile


def run(*args, capture=False):
    return subprocess.run([str(s) for s in args],check=True,text=True,capture_output=capture)


def archive(app, target):
    run('/usr/bin/ditto','-c','-k','--keepParent','--zlibCompressionLevel','9',app,target)


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('app',type=Path)
    parser.add_argument('--identity',required=True,help='Developer ID Application signing identity or its SHA-1 fingerprint')
    parser.add_argument('--profile',required=True,help='notarytool keychain profile name')
    parser.add_argument('--output',required=True,type=Path,help='Destination ZIP')
    args=parser.parse_args()
    if plistlib.loads((args.app/'Contents/Info.plist').read_bytes())['CFBundleIdentifier']!='local.anran.shibapeek':
        parser.error('Expected a Shiba Peek app bundle')
    if args.identity=='-': parser.error('A Developer ID Application certificate is required')
    args.output.parent.mkdir(parents=True,exist_ok=True)
    with tempfile.TemporaryDirectory(dir=args.output.parent) as folder:
        work=Path(folder);app=work/'Shiba Peek.app'
        run('/usr/bin/ditto',args.app,app)
        run('/usr/bin/codesign','--force','--sign',args.identity,'--timestamp','--options','runtime',app)
        run('/usr/bin/codesign','--verify','--strict',app)
        metadata=run('/usr/bin/codesign','-dv','--verbose=4',app,capture=True).stderr
        if 'Authority=Developer ID Application:' not in metadata or 'Timestamp=' not in metadata:
            raise SystemExit('Signing did not produce a timestamped Developer ID Application signature')
        submission=work/'submission.zip';archive(app,submission)
        result=json.loads(run('xcrun','notarytool','submit',submission,'--keychain-profile',args.profile,'--wait','--output-format','json',capture=True).stdout)
        if result.get('status')!='Accepted':
            raise SystemExit('Apple notarization did not succeed. Submission '+str(result.get('id','unknown')))
        run('xcrun','stapler','staple',app)
        ready=work/'verified.zip';archive(app,ready)
        restored=work/'restored';run('/usr/bin/ditto','-x','-k',ready,restored)
        final=restored/app.name
        run('xcrun','stapler','validate',final)
        run('/usr/bin/codesign','--verify','--strict',final)
        run('/usr/sbin/spctl','--assess','--type','execute','--verbose=4',final)
        ready.replace(args.output)
    print('Verified notarized ZIP:',args.output)


if __name__=='__main__': main()
