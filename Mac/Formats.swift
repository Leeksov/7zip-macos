// Extension hints from the 61 handlers in 7zz 26.06 (7zz i), including all
// Windows Format7zF associations, plus common aliases for the same containers.
// Multipart archives are normally opened from .001, .part1.rar, .rar or .zip.
// Signatures and extraction support are determined by 7zz at open time.
let archiveExtensions: Set<String> = [
  "001", "7z", "a", "aaf", "apfs", "apk", "apm", "appx", "ar", "arj", "asc", "avhdx", "b64",
  "blake2b", "blake2s", "blake2sp", "bz2", "bzip2", "cab", "chi", "chm", "chq", "chw", "cksum",
  "cpio", "cramfs", "crc32", "crc64", "deb", "dll", "dmg", "doc", "docx", "elf", "epub", "esd",
  "exe", "ext", "ext2", "ext3", "ext4", "fat", "flv", "gpt", "gz", "gzip", "hfs", "hfsx", "hxi",
  "hxq", "hxr", "hxs", "hxw", "ihex", "img", "ipa", "iso", "jar", "lha", "lib", "lit", "lpimg",
  "lzh", "lzma", "lzma86", "macho", "mbr", "md5", "msi", "mslz", "msm", "msp", "mub", "nsis",
  "ntfs", "obj", "ods", "odt", "ova", "pkg", "pmd", "ppkg", "ppt", "qcow", "qcow2", "qcow2c", "r00",
  "rar", "rpm", "scap", "sha", "sha1", "sha2", "sha224", "sha256", "sha3", "sha3-224", "sha3-256",
  "sha3-384", "sha3-512", "sha384", "sha512", "sha512-224", "sha512-256", "simg", "squashfs", "swf",
  "swm", "sys", "tar", "taz", "tbz", "tbz2", "te", "tgz", "tpz", "txz", "tzst", "udeb", "udf",
  "uefif", "vdi", "vhd", "vhdx", "vmdk", "wim", "xar", "xip", "xls", "xlsx", "xpi", "xxh64", "xz",
  "z", "z01", "zip", "zipx", "zst",
  // Alternate suffixes, including ZIP-based documents and application packages.
  "3mf", "aab", "aar", "apkm", "apks", "appxbundle", "avhd", "bz", "cb7", "cbr", "cbt", "cbz",
  "crx", "docm", "dotm", "dotx", "ear", "jmod", "kmz", "msix", "msixbundle", "nupkg", "odb", "odc",
  "odf", "odg", "odi", "odm", "odp", "oth", "otp", "ots", "ott", "oxps", "potm", "potx", "ppsm",
  "ppsx", "pptm", "pptx", "pyz", "sfx", "sldm", "sldx", "svgz", "tbzip", "tbzip2", "thmx", "tlz",
  "tlzma", "vsdm", "vsdx", "vsix", "war", "whl", "xapk", "xlsb", "xlsm", "xltm", "xltx", "xps",
  "zstd",
]
