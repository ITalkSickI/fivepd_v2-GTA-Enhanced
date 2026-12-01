using System;
using System.Data;
using System.Data.Common;
using System.Reflection;

[assembly: AssemblyTitle("System.Data.SQLite Enhanced compatibility facade")]
[assembly: AssemblyVersion("2.0.2.0")]
[assembly: AssemblyFileVersion("2.0.2.0")]

namespace System.Data.SQLite
{
    public class SQLiteException : DbException
    {
        public SQLiteException()
        {
        }

        public SQLiteException(string message)
            : base(message)
        {
        }
    }

    public sealed class SQLiteConnectionStringBuilder
    {
        public string DataSource { get; set; }

        public bool Pooling { get; set; }

        public override string ToString()
        {
            throw Unsupported();
        }

        private static PlatformNotSupportedException Unsupported()
        {
            return new PlatformNotSupportedException(
                "SQLite is unavailable in FiveM for GTAV Enhanced. " +
                "Configure FivePD to use mysql or mariadb.");
        }
    }

    public sealed class SQLiteConnection : DbConnection
    {
        private string _connectionString;

        public SQLiteConnection(string connectionString)
        {
            _connectionString = connectionString;
            throw Unsupported();
        }

        public override string ConnectionString
        {
            get { return _connectionString; }
            set { _connectionString = value; }
        }

        public override string Database { get { return string.Empty; } }

        public override string DataSource { get { return string.Empty; } }

        public override string ServerVersion { get { return string.Empty; } }

        public override ConnectionState State { get { return ConnectionState.Closed; } }

        public override void ChangeDatabase(string databaseName)
        {
            throw Unsupported();
        }

        public override void Close()
        {
        }

        public override void Open()
        {
            throw Unsupported();
        }

        protected override DbTransaction BeginDbTransaction(
            IsolationLevel isolationLevel)
        {
            throw Unsupported();
        }

        protected override DbCommand CreateDbCommand()
        {
            throw Unsupported();
        }

        private static PlatformNotSupportedException Unsupported()
        {
            return new PlatformNotSupportedException(
                "SQLite is unavailable in FiveM for GTAV Enhanced. " +
                "Configure FivePD to use mysql or mariadb.");
        }
    }
}
