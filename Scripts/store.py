#!/usr/bin/env python3
"""Build a sandboxed QA app or a signed Mac App Store archive. Does not upload anything."""

import argparse
import datetime
import hashlib
import os
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import tempfile


def run(*cmd):
    subprocess.run(cmd, check=True)


def output(*cmd):
    return subprocess.check_output(cmd).decode().strip()


def put(path, data):
    path.write_bytes(plistlib.dumps(data))


def copy(source, destination):
    run("ditto", "--noextattr", "--norsrc", source, destination)


def signature_info(profile, bundle_id):
    profile_data = plistlib.loads(subprocess.check_output(["security", "cms", "-D", "-i", profile]))
    team = profile_data["TeamIdentifier"][0]
    entitlements = profile_data["Entitlements"]
    app_id = entitlements.get("com.apple.application-identifier", "")
    if ("OSX" not in profile_data["Platform"] or app_id != team + "." + bundle_id or
            profile_data.get("ProvisionedDevices") or profile_data.get("ProvisionsAllDevices") or
            entitlements.get("com.apple.security.get-task-allow") or
            profile_data["ExpirationDate"].replace(tzinfo=datetime.timezone.utc) <=
            datetime.datetime.now(datetime.timezone.utc)):
        raise SystemExit("Use a current Mac App Store distribution profile for this app.")
    identities = output("security", "find-identity", "-v", "-p", "codesigning")
    for cert in profile_data["DeveloperCertificates"]:
        fingerprint = hashlib.sha1(cert).hexdigest().upper()  # Keychain identity selector
        for line in identities.splitlines():
            if fingerprint in line and ('"Apple Distribution:' in line or
                                        '"3rd Party Mac Developer Application:' in line):
                return team, app_id, fingerprint, line.split('"')[1]
    raise SystemExit("The distribution identity and its private key are not available in Keychain.")


def add_toolchain(info):
    version, build = output("xcodebuild", "-version").splitlines()
    components = (version.split()[1].split(".") + ["0", "0"])[:3]
    sdk = output("xcrun", "--show-sdk-version")
    platform = Path(output("xcrun", "--show-sdk-platform-path"))
    info.update(
        BuildMachineOSBuild=output("sw_vers", "-buildVersion"),
        DTCompiler="com.apple.compilers.llvm.clang.1_0",
        DTPlatformName="macosx",
        DTPlatformVersion=output("xcrun", "--show-sdk-platform-version"),
        DTPlatformBuild=plistlib.loads((platform / "version.plist").read_bytes())["ProductBuildVersion"],
        DTSDKBuild=output("xcrun", "--show-sdk-build-version"),
        DTSDKName="macosx" + sdk,
        DTXcode=f"{int(components[0]):02d}{components[1]}{components[2]}",
        DTXcodeBuild=build.split()[-1],
    )


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--sandbox-test", action="store_true", help="Local ad hoc QA with a separate bundle ID")
    mode.add_argument("--profile", type=Path, help="Mac App Store .provisionprofile")
    parser.add_argument("--package", action="store_true", help="Also sign an installer using the matching team")
    args = parser.parse_args()
    if args.package and not args.profile:
        parser.error("--package requires --profile")
    if args.profile:
        args.profile = args.profile.expanduser().resolve(strict=True)
    os.chdir(Path(__file__).resolve().parents[1])
    run("Scripts/build.sh")
    dest = Path(".build/store")
    dest.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="bloodcsv-distribution-") as work:
        temp = Path(work)
        archive = temp / "bloodCSV.xcarchive"
        app = archive / "Products/Applications/bloodCSV.app"
        run("ditto", "-x", "-k", "--noextattr", "--norsrc", ".build/app/bloodCSV.zip", app.parent)
        info_path = app / "Contents/Info.plist"
        info = plistlib.loads(info_path.read_bytes())
        add_toolchain(info)
        entitlements = plistlib.loads(Path("Resources/AppStore.entitlements").read_bytes())
        identity = "-"
        if args.sandbox_test:
            name = "bloodCSV Sandbox"
            info.update(CFBundleIdentifier="app.bloodcsv.sandbox-tests", CFBundleName=name,
                        CFBundleDisplayName=name, CFBundleExecutable=name)
            (app / "Contents/MacOS/bloodCSV").rename(app / "Contents/MacOS" / name)
            # QA must not register itself as a CSV editor.
            del info["CFBundleDocumentTypes"], info["UTImportedTypeDeclarations"]
            app = app.rename(app.with_name(name + ".app"))
        else:
            team, app_id, identity, label = signature_info(args.profile, info["CFBundleIdentifier"])
            entitlements["com.apple.application-identifier"] = app_id
            entitlements["com.apple.developer.team-identifier"] = team
            shutil.copyfile(args.profile, app / "Contents/embedded.provisionprofile")
        put(app / "Contents/Info.plist", info)
        put(temp / "app.entitlements", entitlements)
        run("codesign", "--force", "--options", "runtime", "--timestamp=none", "--sign", identity,
            "--entitlements", temp / "app.entitlements", app)
        run("codesign", "--verify", "--deep", "--strict", app)
        signed = plistlib.loads(subprocess.check_output(["codesign", "-d", "--xml", "--entitlements", "-", app],
                                                       stderr=subprocess.DEVNULL))
        if signed != entitlements:
            raise SystemExit("Unexpected signed entitlements.")
        if args.sandbox_test:
            target = dest / app.name
            if target.is_dir():
                shutil.rmtree(target)
            copy(app, target)
            print(target)
            return
        version = info["CFBundleShortVersionString"]
        build = info["CFBundleVersion"]
        properties = dict(ApplicationPath="Applications/" + app.name,
                          Architectures=output("lipo", "-archs", app / "Contents/MacOS/bloodCSV").split(),
                          CFBundleIdentifier=info["CFBundleIdentifier"], CFBundleShortVersionString=version,
                          CFBundleVersion=build, SigningIdentity=label, Team=team)
        put(archive / "Info.plist", dict(ArchiveVersion=2,
            CreationDate=datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None),
            Name="bloodCSV", SchemeName="bloodCSV", ApplicationProperties=properties))
        symbols = Path(".build/app/bloodCSV.app.dSYM")
        binary = app / "Contents/MacOS/bloodCSV"
        if output("dwarfdump", "--uuid", symbols).split()[1] != output("dwarfdump", "--uuid", binary).split()[1]:
            raise SystemExit("dSYM does not match the binary.")
        copy(symbols, archive / "dSYMs" / symbols.name)
        target = dest / f"bloodCSV-{version}-{build}.xcarchive"
        if target.is_dir():
            shutil.rmtree(target)
        copy(archive, target)
        print(target)
        if args.package:
            identities = output("security", "find-identity", "-v", "-p", "basic")
            installer = re.search(r'\"(3rd Party Mac Developer Installer: [^"]+ \(' + re.escape(team) +
                                  r'\))\"', identities)
            if not installer:
                raise SystemExit("No Mac Installer Distribution identity for this team in Keychain.")
            pkg = temp / f"bloodCSV-{version}-{build}.pkg"
            run("productbuild", "--component", app, "/Applications", "--sign", installer.group(1), pkg)
            run("pkgutil", "--check-signature", pkg)
            shutil.copyfile(pkg, dest / pkg.name)
            print(dest / pkg.name)


if __name__ == "__main__":
    main()
