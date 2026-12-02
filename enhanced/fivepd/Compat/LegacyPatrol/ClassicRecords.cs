using System;
using System.Data;
using System.Globalization;
using FivePD.Server.Database;
using Newtonsoft.Json;
using Newtonsoft.Json.Linq;

namespace FivePD.IA.LegacyPatrol
{
    // The original forms don't require an Enhanced incident or a linked NPC.
    // Keep their fields intact in the same database, without inventing those links.
    public sealed class ClassicRecords
    {
        private readonly IDatabaseConnectionFactory _database;
        private bool _ready;

        private const string Create = "CREATE TABLE IF NOT EXISTS fivepd_classic_records (" +
            "Id CHAR(32) CHARACTER SET ascii COLLATE ascii_bin NOT NULL," +
            "OwnerId INT NOT NULL, Kind TINYINT UNSIGNED NOT NULL," +
            "CreatedAt DATETIME(6) NOT NULL, Payload MEDIUMTEXT NOT NULL," +
            "PRIMARY KEY (Id), INDEX idx_fivepd_classic_owner (OwnerId, Kind, CreatedAt)," +
            "CONSTRAINT fk_fivepd_classic_owner FOREIGN KEY (OwnerId) REFERENCES fivepd_users (Id) ON DELETE CASCADE" +
            ") ENGINE=InnoDB DEFAULT CHARSET=utf8mb4";

        public ClassicRecords(IDatabaseConnectionFactory database) { _database = database; }

        public JObject Execute(int owner, JObject request)
        {
            if (owner <= 0 || request == null) { return Error("Kein gültiges FivePD-Profil."); }
            string action = Text(request["Action"], 10);
            if (action == "name") { return ChangeName(owner, Text(request["Name"], 125)); }
            if (action == "list")
            {
                using (var scope = _database.CreateScope())
                {
                    EnsureTable(scope.Connection);
                    return List(scope.Connection, owner);
                }
            }
            int kind = Array.IndexOf(new[] { "default", "arrest", "ped", "vehicle" }, Text(request["Kind"], 10));
            if (kind < 0 || (action != "add" && action != "delete")) { return Error("Ungültiger Aktenvorgang."); }

            string caseId = null;
            JObject record = null;
            if (action == "add")
            {
                record = Normalize(kind, request["Record"] as JObject);
                if (record == null) { return Error("Bitte prüfe die Pflichtfelder und die Länge der Eingaben."); }
                caseId = Guid.NewGuid().ToString("N");
            }
            else
            {
                caseId = Text(request["Id"], 32);
                Guid ignored;
                if (!Guid.TryParseExact(caseId, "N", out ignored)) { return Error("Ungültige Aktennummer."); }
            }

            using (var scope = _database.CreateScope())
            {
                var connection = scope.Connection;
                EnsureTable(connection);
                using (var command = connection.CreateCommand())
                {
                    Bind(command, "@Owner", DbType.Int32, owner);
                    Bind(command, "@Kind", DbType.Byte, kind);
                    Bind(command, "@Id", DbType.String, caseId);
                    if (action == "delete")
                    {
                        command.CommandText = "DELETE FROM fivepd_classic_records WHERE OwnerId = @Owner AND Kind = @Kind AND Id = @Id";
                        return command.ExecuteNonQuery() == 1 ? Success() : Error("Diese Akte gehört nicht zu deinem Classic-Archiv.");
                    }

                    command.CommandText = "INSERT INTO fivepd_classic_records (Id, OwnerId, Kind, CreatedAt, Payload) " +
                        "SELECT @Id, @Owner, @Kind, UTC_TIMESTAMP(6), @Payload WHERE (SELECT COUNT(*) FROM fivepd_classic_records " +
                        "WHERE OwnerId = @Owner AND Kind IN (@Kind1, @Kind2)) < 100";
                    Bind(command, "@Kind1", DbType.Byte, kind < 2 ? 0 : 2);
                    Bind(command, "@Kind2", DbType.Byte, kind < 2 ? 1 : 3);
                    Bind(command, "@Payload", DbType.String, record.ToString(Formatting.None));
                    if (command.ExecuteNonQuery() != 1) { return Error("Das Classic-Archiv hat sein Limit von 100 Akten pro Kategorie erreicht."); }
                    return new JObject { { "Status", true }, { "Id", caseId } };
                }
            }
        }

        private JObject ChangeName(int owner, string value)
        {
            if (string.IsNullOrWhiteSpace(value)) { return Error("Bitte gib einen gültigen Anzeigenamen ein."); }
            string name = value.Trim();
            foreach (char character in name) { if (char.IsControl(character)) { return Error("Der Name enthält ungültige Zeichen."); } }
            using (var scope = _database.CreateScope())
            using (var command = scope.Connection.CreateCommand())
            {
                command.CommandText = "UPDATE fivepd_users SET Name = @Name WHERE Id = @Owner AND AccessFivePD = 1";
                Bind(command, "@Name", DbType.String, name);
                Bind(command, "@Owner", DbType.Int32, owner);
                return command.ExecuteNonQuery() == 1 ? Success() : Error("Das Profil konnte nicht geändert werden.");
            }
        }

        private void EnsureTable(IDbConnection connection)
        {
            if (_ready) { return; }
            using (var command = connection.CreateCommand())
            {
                command.CommandText = "SELECT Id, OwnerId, Kind, CreatedAt, Payload FROM fivepd_classic_records LIMIT 0";
                try { using (command.ExecuteReader()) { } }
                catch (System.Data.Common.DbException)
                {
                    // Existing tables only require normal DML grants. Initialize a new archive once.
                    command.CommandText = Create;
                    command.ExecuteNonQuery();
                }
            }
            _ready = true;
        }

        private static JObject List(IDbConnection connection, int owner)
        {
            var reports = new JArray();
            var citations = new JArray();
            using (var command = connection.CreateCommand())
            {
                command.CommandText = "SELECT Id, Kind, Payload FROM fivepd_classic_records WHERE OwnerId = @Owner " +
                    "ORDER BY CreatedAt DESC, Id DESC LIMIT 200";
                Bind(command, "@Owner", DbType.Int32, owner);
                using (var reader = command.ExecuteReader())
                {
                    while (reader.Read())
                    {
                        int kind = Convert.ToInt32(reader.GetValue(1), CultureInfo.InvariantCulture);
                        if (kind < 0 || kind > 3) { continue; }
                        var payload = JsonConvert.DeserializeObject<JObject>(reader.GetString(2), ClassicMdt.JsonSettings);
                        var record = Normalize(kind, payload);
                        if (record == null) { continue; }
                        if (kind < 2)
                        {
                            if (kind == 1) { record["date"] = record["dateOfArrest"]; record["time"] = record["timeOfArrest"]; }
                            record["caseID"] = reader.GetString(0);
                            record["isCompleted"] = true;
                            record["type"] = kind == 0 ? "default" : "arrest";
                            reports.Add(record);
                        }
                        else
                        {
                            record["citationID"] = reader.GetString(0);
                            record["type"] = kind == 2 ? "ped" : "vehicle";
                            citations.Add(record);
                        }
                    }
                }
            }
            return new JObject { { "Status", true }, { "Reports", reports }, { "Citations", citations } };
        }

        // Keep only fields actually read by the original MDT. Ownership, IDs and completion
        // are always derived server-side, including when a client supplies conflicting fields.
        private static JObject Normalize(int kind, JObject source)
        {
            if (source == null) { return null; }
            var record = new JObject();
            if (kind == 0)
            {
                if (!Required(source, record, "report", 1000)) { return null; }
                Copy(source, record, "location", 125); Copy(source, record, "officer", 125);
                Copy(source, record, "date", 32); Copy(source, record, "time", 24);
                record["call"] = Text(source["call"], 125) ?? "Report";
                record["involved"] = Strings(source["involved"], 32, 125);
                record["victims"] = Strings(source["victims"], 32, 50);
                record["suspects"] = Strings(source["suspects"], 32, 50);
            }
            else if (kind == 1)
            {
                if (!Required(source, record, "defendantName", 50) || !Required(source, record, "factsOfArrest", 1000)) { return null; }
                Copy(source, record, "street", 25); Copy(source, record, "city", 30); Copy(source, record, "zip", 10);
                Copy(source, record, "arrestingOfficer", 125); Copy(source, record, "dateOfArrest", 32); Copy(source, record, "timeOfArrest", 24);
                record["charges"] = Strings(source["charges"], 15, 160);
            }
            else
            {
                int amount;
                var violations = Strings(source["violations"], 32, 160);
                bool points = source["isPoint"] != null && source["isPoint"].Type == JTokenType.Boolean && (bool)source["isPoint"];
                if (!Required(source, record, "name", 100) || violations.Count == 0 ||
                    !int.TryParse(source["amount"] == null ? null : source["amount"].ToString(), NumberStyles.None, CultureInfo.InvariantCulture, out amount) ||
                    amount < 0 || amount > (points ? 100 : 1000000)) { return null; }
                Copy(source, record, "address", 125); Copy(source, record, "location", 125);
                Copy(source, record, "date", 32); Copy(source, record, "time", 24);
                Copy(source, record, "licensePlate", 16); Copy(source, record, "vehicle", 100);
                record["amount"] = amount; record["isPoint"] = points; record["violations"] = violations;
            }
            if (kind < 2)
            {
                var signature = Text(source["signature"], 10240);
                if (signature != null)
                {
                    foreach (char value in signature)
                    {
                        if (!(value >= 'A' && value <= 'Z') && !(value >= 'a' && value <= 'z') &&
                            !(value >= '0' && value <= '9') && value != '+' && value != '-' && value != '$') { signature = null; break; }
                    }
                }
                record["signature"] = signature ?? "";
            }
            return record;
        }

        private static JArray Strings(JToken token, int count, int maxLength)
        {
            var result = new JArray();
            var values = token as JArray;
            if (values == null) { return result; }
            for (int i = 0; i < values.Count && i < count; i++)
            {
                string text = Text(values[i], maxLength);
                if (!string.IsNullOrWhiteSpace(text)) { result.Add(text); }
            }
            return result;
        }

        private static bool Required(JObject source, JObject target, string key, int max)
        {
            string text = Text(source[key], max);
            if (string.IsNullOrWhiteSpace(text)) { return false; }
            target[key] = text;
            return true;
        }

        private static void Copy(JObject source, JObject target, string key, int max)
        {
            target[key] = Text(source[key], max) ?? "";
        }

        private static string Text(JToken token, int max)
        {
            if (token == null || token.Type != JTokenType.String) { return null; }
            string value = (string)token;
            return value.Length > max ? null : value;
        }

        internal static void Bind(IDbCommand command, string name, DbType type, object value)
        {
            var parameter = command.CreateParameter();
            parameter.ParameterName = name;
            parameter.DbType = type;
            parameter.Value = value;
            command.Parameters.Add(parameter);
        }

        internal static JObject Success() { return new JObject { { "Status", true } }; }
        internal static JObject Error(string message) { return new JObject { { "Status", false }, { "Message", message } }; }
    }
}
