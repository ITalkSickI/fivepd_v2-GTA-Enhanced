using System;
using System.Reflection;

[assembly: AssemblyTitle("SQLitePCLRaw Enhanced compatibility facade")]
[assembly: AssemblyVersion("3.0.5.3129")]
[assembly: AssemblyFileVersion("3.0.5.3129")]

namespace SQLitePCL
{
    public static class Batteries_V2
    {
        public static void Init()
        {
            throw new PlatformNotSupportedException(
                "SQLite is unavailable in FiveM for GTAV Enhanced. " +
                "Configure FivePD to use mysql or mariadb.");
        }
    }
}
