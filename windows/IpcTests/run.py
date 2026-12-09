"""Run the production IPC reader against disposable local pipes. Requires a .NET SDK 8+."""
import argparse
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
from devbox_fixture import verify, verify_real_proxy


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--dotnet', default=shutil.which('dotnet') or 'dotnet')
    parser.add_argument('--codex-proxy', help='Also exercise this installed Codex CLI with a disposable Unix socket on macOS/Linux.')
    options = parser.parse_args()
    dotnet = options.dotnet
    project = Path(__file__).with_name('IpcChecks.csproj').resolve()
    with tempfile.TemporaryDirectory(prefix='shiba-ipc-tests-') as name:
        root = Path(name)
        env = dict(os.environ, CODEX_HOME=str(root / 'codex'), COPILOT_HOME=str(root / 'copilot'),
                   DOTNET_CLI_HOME=str(root / 'sdk-home'), DOTNET_NOLOGO='1',
                   DOTNET_SKIP_FIRST_TIME_EXPERIENCE='1', DOTNET_CLI_TELEMETRY_OPTOUT='1')
        major = int(subprocess.check_output([dotnet, '--version'], env=env, text=True).split('.')[0])
        if major < 8:
            raise SystemExit('Install .NET SDK 8 or later to run the IPC tests.')
        native = os.name == 'nt'
        target = 'net48' if native else 'net%d.0' % major
        output = root / 'bin'
        build = [dotnet, 'build', str(project), '-c', 'Release', '--nologo', '-v:q',
                 '--artifacts-path', str(root / 'artifacts'), '-o', str(output), '-p:IpcTargetFramework='+target]
        if not native:
            config = root / 'NuGet.Config'
            config.write_text('<configuration><packageSources><clear/></packageSources></configuration>')
            build.extend(['--configfile', str(config)])
        subprocess.run(build, cwd=root, env=env, check=True)
        command = [str(output / 'IpcChecks.exe')] if native else [dotnet, str(output / 'IpcChecks.dll')]
        subprocess.run(command, cwd=root, env=env, check=True, timeout=60)
        verify(command, root, env)
        if options.codex_proxy:
            verify_real_proxy(command, root, env, options.codex_proxy)


if __name__ == '__main__':
    main()
