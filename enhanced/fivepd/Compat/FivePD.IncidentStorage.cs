using System;
using System.Data;
using FivePD.Server.Database;
using FivePD.Server.Models;

namespace FivePD.EnhancedCompat
{
    public static class IncidentStorage
    {
        public static IncidentHistory Save(IDatabaseConnectionFactory database, IncidentHistory incident)
        {
            if (incident == null)
            {
                throw new ArgumentNullException("incident");
            }
            if (string.IsNullOrWhiteSpace(incident.IncidentId) || incident.IncidentId.Length > 255)
            {
                throw new ArgumentException("An incident history requires a valid incident ID.", "incident");
            }

            // IncidentHistoryService looks records up by the incident's ID, not by an auto-increment column.
            string id = incident.IncidentId;
            using (var scope = database.CreateScope())
            {
                var connection = scope.Connection;
                using (var transaction = connection.BeginTransaction())
                using (var command = connection.CreateCommand())
                {
                    command.Transaction = transaction;
                    ConfigureInsert(command, incident, id);
                    command.ExecuteNonQuery();
                    if (incident.Users != null)
                    {
                        foreach (var member in incident.Users)
                        {
                            if (member != null)
                            {
                                int userId = member.User == null ? member.UserId : member.User.Id;
                                InsertUser(connection, transaction, id, userId);
                            }
                        }
                    }
                    transaction.Commit();
                }
            }

            incident.Id = id;
            return incident;
        }

        public static void AttachUser(IDatabaseConnectionFactory database, IncidentHistory incident, User user)
        {
            if (incident == null || string.IsNullOrWhiteSpace(incident.Id) || user == null || user.Id <= 0)
            {
                return;
            }
            using (var scope = database.CreateScope())
            {
                InsertUser(scope.Connection, null, incident.Id, user.Id);
            }
        }

        private static void ConfigureInsert(IDbCommand command, IncidentHistory incident, string id)
        {
            command.CommandText = "INSERT INTO fivepd_incident_histories " +
                "(Id, IncidentId, Title, Description, Location, Priority, Type, GeneratedAt) " +
                "VALUES (@Id, @IncidentId, @Title, @Description, @Location, @Priority, @Type, @GeneratedAt)";
            Add(command, "@Id", DbType.String, id);
            Add(command, "@IncidentId", DbType.String, incident.IncidentId);
            Add(command, "@Title", DbType.String, incident.Title);
            Add(command, "@Description", DbType.String, incident.Description);
            Add(command, "@Location", DbType.String, incident.Location);
            Add(command, "@Priority", DbType.Int32, (int)incident.Priority);
            Add(command, "@Type", DbType.Int32, (int)incident.Type);
            Add(command, "@GeneratedAt", DbType.DateTime, incident.GeneratedAt);
        }

        private static void InsertUser(IDbConnection connection, IDbTransaction transaction, string id, int userId)
        {
            if (userId <= 0)
            {
                return;
            }
            using (var command = connection.CreateCommand())
            {
                command.Transaction = transaction;
                command.CommandText = "INSERT INTO fivepd_incident_history_users (IncidentHistoryId, UserId) " +
                    "SELECT @Id, @UserId WHERE NOT EXISTS (SELECT 1 FROM fivepd_incident_history_users " +
                    "WHERE IncidentHistoryId = @Id AND UserId = @UserId)";
                Add(command, "@Id", DbType.String, id);
                Add(command, "@UserId", DbType.Int32, userId);
                command.ExecuteNonQuery();
            }
        }

        private static void Add(IDbCommand command, string name, DbType type, object value)
        {
            var parameter = command.CreateParameter();
            parameter.ParameterName = name;
            parameter.DbType = type;
            parameter.Value = value ?? DBNull.Value;
            command.Parameters.Add(parameter);
        }

        public static bool IsMySqlConnectionError(int number, string sqlState)
        {
            if (!string.IsNullOrEmpty(sqlState))
            {
                if (sqlState.StartsWith("08", StringComparison.Ordinal))
                {
                    return true;
                }
                // SQL errors (constraints, syntax, deadlock, etc.) do not imply a lost connection.
                if (sqlState.StartsWith("23", StringComparison.Ordinal) || sqlState.StartsWith("42", StringComparison.Ordinal) ||
                    sqlState.StartsWith("40", StringComparison.Ordinal))
                {
                    return false;
                }
            }
            switch (number)
            {
                case 1040: // Connection count limit
                case 1042: // Unable to connect
                case 1043: // Handshake failure
                case 1053: // Server shutdown
                case 1927: // MariaDB connection killed
                case 2002:
                case 2003:
                case 2005:
                case 2006:
                case 2013:
                case 2055:
                    return true;
                default:
                    return false;
            }
        }
    }
}
