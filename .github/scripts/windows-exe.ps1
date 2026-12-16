# Gives playthrough.exe what Windows expects of a program it can trust: a version resource naming
# Playthrough (product, company, description, version, original file name), an application manifest
# and the Playthrough icon. A Lune standalone is lune.exe with the bundled script appended after a
# trailer (payload length, big-endian u64, then "cr3sc3nt"), and the resource API drops anything
# after the image, so the script is cut off first and put back after.
#   windows-exe.ps1 -Exe build\playthrough-windows-x86_64.exe -Version 0.3.0 -Icons docs\assets\icon-64.png,docs\assets\icon-128.png
param(
	[Parameter(Mandatory)] [string] $Exe,
	[Parameter(Mandatory)] [string] $Version,
	[Parameter(Mandatory)] [string[]] $Icons
)
$ErrorActionPreference = "Stop"
$Icons = $Icons -split "," # -File passes a list as one string

Add-Type -TypeDefinition @"
using System;
using System.Collections.Generic;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;

public static class WindowsExe {
	[DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
	static extern IntPtr BeginUpdateResource(string file, bool deleteExisting);
	[DllImport("kernel32.dll", SetLastError = true)]
	static extern bool UpdateResource(IntPtr update, IntPtr type, IntPtr name, ushort language, byte[] data, uint size);
	[DllImport("kernel32.dll", SetLastError = true)]
	static extern bool EndUpdateResource(IntPtr update, bool discard);

	const ushort LANGUAGE = 1033; // en-US

	static void Pad(MemoryStream stream) {
		while (stream.Length % 4 != 0) stream.WriteByte(0);
	}

	// One node of a version resource: wLength, wValueLength, wType, key, value, children; each
	// part starts on 4 bytes.
	static byte[] Node(string key, ushort type, byte[] value, ushort valueLength, IList<byte[]> children) {
		var stream = new MemoryStream();
		var writer = new BinaryWriter(stream);
		writer.Write((ushort)0);
		writer.Write(valueLength);
		writer.Write(type);
		writer.Write(Encoding.Unicode.GetBytes(key + "\0"));
		Pad(stream);
		if (value != null) writer.Write(value);
		foreach (var child in children) {
			Pad(stream);
			writer.Write(child);
		}
		var bytes = stream.ToArray();
		BitConverter.GetBytes((ushort)bytes.Length).CopyTo(bytes, 0);
		return bytes;
	}

	static byte[] Text(string key, string value) {
		return Node(key, 1, Encoding.Unicode.GetBytes(value + "\0"), (ushort)(value.Length + 1), new byte[0][]);
	}

	public static byte[] VersionInfo(int major, int minor, int patch, string[] keys, string[] values) {
		var fixedInfo = new MemoryStream();
		var fixedWriter = new BinaryWriter(fixedInfo);
		uint ms = (uint)((major << 16) | minor), ls = (uint)(patch << 16);
		foreach (uint field in new uint[] {
			0xFEEF04BD, 0x00010000, ms, ls, ms, ls, 0x3F, 0, 0x00040004 /* VOS_NT_WINDOWS32 */, 1 /* VFT_APP */, 0, 0, 0
		}) fixedWriter.Write(field);
		var texts = new List<byte[]>();
		for (int i = 0; i < keys.Length; i++) texts.Add(Text(keys[i], values[i]));
		var table = Node("040904b0", 1, null, 0, texts);
		var stringInfo = Node("StringFileInfo", 1, null, 0, new[] { table });
		var translation = Node("Translation", 0, new byte[] { 0x09, 0x04, 0xB0, 0x04 }, 4, new byte[0][]);
		var varInfo = Node("VarFileInfo", 1, null, 0, new[] { translation });
		return Node("VS_VERSION_INFO", 0, fixedInfo.ToArray(), 52, new[] { stringInfo, varInfo });
	}

	// RT_GROUP_ICON's directory over RT_ICON entries 1..n, each a PNG (Windows Vista and later).
	public static byte[] IconGroup(IList<byte[]> pngs) {
		var stream = new MemoryStream();
		var writer = new BinaryWriter(stream);
		writer.Write((ushort)0);
		writer.Write((ushort)1);
		writer.Write((ushort)pngs.Count);
		for (int i = 0; i < pngs.Count; i++) {
			var png = pngs[i];
			// The PNG's IHDR: width and height, big-endian, at bytes 16 and 20.
			int width = (png[16] << 24) | (png[17] << 16) | (png[18] << 8) | png[19];
			int height = (png[20] << 24) | (png[21] << 16) | (png[22] << 8) | png[23];
			writer.Write((byte)(width >= 256 ? 0 : width));
			writer.Write((byte)(height >= 256 ? 0 : height));
			writer.Write((byte)0);
			writer.Write((byte)0);
			writer.Write((ushort)1);
			writer.Write((ushort)32);
			writer.Write((uint)png.Length);
			writer.Write((ushort)(i + 1));
		}
		return stream.ToArray();
	}

	public static void Write(string file, byte[] versionInfo, string manifest, IList<byte[]> pngs) {
		var update = BeginUpdateResource(file, false);
		if (update == IntPtr.Zero) throw new System.ComponentModel.Win32Exception();
		Action<int, int, byte[]> put = (type, name, data) => {
			if (!UpdateResource(update, (IntPtr)type, (IntPtr)name, LANGUAGE, data, (uint)data.Length))
				throw new System.ComponentModel.Win32Exception();
		};
		put(16, 1, versionInfo); // RT_VERSION
		put(24, 1, Encoding.UTF8.GetBytes(manifest)); // RT_MANIFEST
		for (int i = 0; i < pngs.Count; i++) put(3, i + 1, pngs[i]); // RT_ICON
		put(14, 1, IconGroup(pngs)); // RT_GROUP_ICON
		if (!EndUpdateResource(update, false)) throw new System.ComponentModel.Win32Exception();
	}
}
"@

$path = (Resolve-Path $Exe).Path
$bytes = [IO.File]::ReadAllBytes($path)
$magic = [Text.Encoding]::ASCII.GetString($bytes, $bytes.Length - 8, 8)
if ($magic -ne "cr3sc3nt") { throw "$Exe is not a Lune standalone (no cr3sc3nt trailer)" }
[uint64] $payload = 0
foreach ($i in ($bytes.Length - 16)..($bytes.Length - 9)) { $payload = $payload * 256 + $bytes[$i] }
$imageLength = $bytes.Length - 16 - [int64] $payload
if ($imageLength -le 0) { throw "$Exe has a trailer longer than the file" }
$image = New-Object byte[] $imageLength
[Array]::Copy($bytes, $image, $imageLength)
$tail = New-Object byte[] ($bytes.Length - $imageLength)
[Array]::Copy($bytes, $imageLength, $tail, 0, $tail.Length)

$numbers = [regex]::Match($Version, '^(\d+)\.(\d+)\.(\d+)')
if (-not $numbers.Success) { throw "version $Version is not MAJOR.MINOR.PATCH" }
$strings = [ordered]@{
	CompanyName = "Blockout Games"
	FileDescription = "Playthrough: tests for Roblox games"
	FileVersion = $Version
	InternalName = "playthrough"
	LegalCopyright = "Copyright (c) Blockout Games. MIT License."
	OriginalFilename = "playthrough.exe"
	ProductName = "Playthrough"
	ProductVersion = $Version
}
$versionInfo = [WindowsExe]::VersionInfo([int] $numbers.Groups[1].Value, [int] $numbers.Groups[2].Value, [int] $numbers.Groups[3].Value, [string[]] $strings.Keys, [string[]] $strings.Values)
$manifest = @"
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<assembly xmlns="urn:schemas-microsoft-com:asm.v1" manifestVersion="1.0">
  <assemblyIdentity type="win32" name="BlockoutGames.Playthrough" version="$($numbers.Groups[1].Value).$($numbers.Groups[2].Value).$($numbers.Groups[3].Value).0" processorArchitecture="*"/>
  <description>Playthrough: tests for Roblox games</description>
  <trustInfo xmlns="urn:schemas-microsoft-com:asm.v3">
    <security><requestedPrivileges><requestedExecutionLevel level="asInvoker" uiAccess="false"/></requestedPrivileges></security>
  </trustInfo>
  <compatibility xmlns="urn:schemas-microsoft-com:compatibility.v1">
    <application><supportedOS Id="{8e0f7a12-bfb3-4fe8-b9a5-48fd50a15a9a}"/></application>
  </compatibility>
  <application xmlns="urn:schemas-microsoft-com:asm.v3">
    <windowsSettings><longPathAware xmlns="http://schemas.microsoft.com/SMI/2016/WindowsSettings">true</longPathAware></windowsSettings>
  </application>
</assembly>
"@
$pngs = [Collections.Generic.List[byte[]]]::new()
foreach ($icon in $Icons) { $pngs.Add([IO.File]::ReadAllBytes((Resolve-Path $icon).Path)) }

$work = "$path.image"
[IO.File]::WriteAllBytes($work, $image)
[WindowsExe]::Write($work, $versionInfo, $manifest, $pngs)
$stamped = [IO.File]::ReadAllBytes($work)
Remove-Item $work
$out = [IO.File]::Open($path, [IO.FileMode]::Create)
$out.Write($stamped, 0, $stamped.Length)
$out.Write($tail, 0, $tail.Length)
$out.Close()
Write-Output "stamped $Exe as Playthrough $Version ($($stamped.Length) byte image, $($tail.Length) byte script)"
