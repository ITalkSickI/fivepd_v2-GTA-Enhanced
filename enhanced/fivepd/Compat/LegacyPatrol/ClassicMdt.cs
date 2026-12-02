using System;
using System.Collections.Generic;
using System.Data;
using System.Linq;
using System.Threading.Tasks;
using CitizenFX.Core;
using FivePD.Server.API;
using FivePD.Server.Database;
using FivePD.Server.EntityWrappers;
using FivePD.Server.Interfaces;
using FivePD.Server.Interfaces.Addons;
using Newtonsoft.Json;
using Newtonsoft.Json.Linq;

namespace FivePD.IA.LegacyPatrol
{
    internal sealed class ClassicMdt
    {
        internal static readonly JsonSerializerSettings JsonSettings = new JsonSerializerSettings
        {
            DateParseHandling = DateParseHandling.None, MaxDepth = 12, TypeNameHandling = TypeNameHandling.None
        };

        private readonly IDatabaseConnectionFactory _database;
        private readonly ClassicRecords _records;
        private readonly IAssistanceServiceManagerService _assistance;
        private readonly IEntityService _entities;
        private readonly IAddonLoggerService _logger;

        private sealed class NativeRequest
        {
            internal int Service;
            internal Guid Id;
        }

        private readonly Dictionary<string, NativeRequest> _native = new Dictionary<string, NativeRequest>();
        private readonly Dictionary<string, DateTime> _lastService = new Dictionary<string, DateTime>();
        private readonly Dictionary<string, DateTime> _lastRecord = new Dictionary<string, DateTime>();
        private DateTime _nextErrorLog;

        internal ClassicMdt(IDatabaseConnectionFactory database, IAssistanceServiceManagerService assistance,
            IEntityService entities, IAddonLoggerService logger)
        {
            _database = database; _records = new ClassicRecords(database); _assistance = assistance; _entities = entities; _logger = logger;
        }

        internal void Handle([FromSource] Player source, int token, string operation, string json)
        {
            if (source == null || token <= 0 || (operation != "record" && operation != "service")) { return; }
            try
            {
                var player = FPlayer.FromPlayer(source);
                var user = player == null ? null : player.User;
                if (user == null || user.Id <= 0 || !user.AccessFivePD || user.FirstLogin)
                {
                    Reply(source, token, ClassicRecords.Error("Schließe zuerst die Einrichtung des FivePD-Profils ab."));
                    return;
                }
                if (string.IsNullOrEmpty(json) || json.Length > 32768)
                {
                    Reply(source, token, ClassicRecords.Error("Ungültige oder zu große Anfrage."));
                    return;
                }
                var now = DateTime.UtcNow;
                var rate = operation == "record" ? _lastRecord : _lastService;
                DateTime last;
                if (rate.TryGetValue(source.Handle, out last) && now - last < TimeSpan.FromMilliseconds(operation == "record" ? 400 : 1000))
                {
                    Reply(source, token, ClassicRecords.Error("Bitte kurz warten und erneut versuchen."));
                    return;
                }
                rate[source.Handle] = now;
                var request = JsonConvert.DeserializeObject<JObject>(json, JsonSettings);
                if (operation == "record")
                {
                    var result = _records.Execute(user.Id, request);
                    if (request != null && (string)request["Action"] == "name" && (bool)result["Status"]) { player.ClearCache(); }
                    Reply(source, token, result);
                }
                else { var pending = HandleService(source, player, token, request); }
            }
            catch (Exception error) { Fail(source, token, error); }
        }

        private async Task HandleService(Player source, FPlayer player, int token, JObject request)
        {
            var owner = source.Handle;
            try
            {
                if (request == null || request["Service"] == null || request["Service"].Type != JTokenType.Integer ||
                    request["Cancel"] == null || request["Cancel"].Type != JTokenType.Boolean)
                {
                    Reply(source, token, ClassicRecords.Error("Ungültiger Dienst.")); return;
                }
                int service = (int)request["Service"];
                bool cancel = (bool)request["Cancel"];
                var officer = LegacyPatrolMenu.Officer(player);
                if (officer == null || service < 0 || service > 7)
                {
                    Reply(source, token, ClassicRecords.Error("Du musst im Dienst sein, um Hilfe anzufordern.")); return;
                }

                // Legacy service numbers from the original client: ambulance, tow, prisoner, fire, coroner, air, animal, mechanic.
                int legacyIndex = new[] { -1, -1, 3, 0, -1, 1, 4, 2 }[service];
                if (legacyIndex >= 0)
                {
                    if (cancel)
                    {
                        Reply(source, token, LegacyResponses.IsActive(player.NetId, legacyIndex) && LegacyResponses.Cancel(player.NetId)
                            ? WithMessage("Anforderung abgebrochen.") : ClassicRecords.Error("Für diesen Dienst ist keine Anforderung aktiv."));
                    }
                    else
                    {
                        if (_native.ContainsKey(owner) || LegacyResponses.AnyActive(player.NetId))
                        {
                            Reply(source, token, ClassicRecords.Error("Eine Hilfeleistung ist bereits aktiv.")); return;
                        }
                        var detainee = legacyIndex == 3 ? LegacyPatrolMenu.FindDetainee(officer) : null;
                        var result = LegacyResponses.Request(player, officer, legacyIndex, _entities, detainee);
                        Reply(source, token, LegacyResponses.IsActive(player.NetId, legacyIndex) ? WithMessage(result) : ClassicRecords.Error(result));
                    }
                    return;
                }

                NativeRequest native;
                if (cancel)
                {
                    if (!_native.TryGetValue(owner, out native) || native.Service != service)
                    {
                        Reply(source, token, ClassicRecords.Error("Für diesen Dienst ist keine Anforderung aktiv.")); return;
                    }
                    Cancel(owner);
                    Reply(source, token, WithMessage("Anforderung abgebrochen.")); return;
                }
                if (_native.ContainsKey(owner) || LegacyResponses.AnyActive(player.NetId) || _native.Count >= 12)
                {
                    Reply(source, token, ClassicRecords.Error("Eine Hilfeleistung ist bereits aktiv oder die Dienste sind ausgelastet.")); return;
                }

                var typeName = service == 0 ? "Ambulance" : service == 1 ? "Towing" : "Coroner";
                var available = _assistance.AvailableServices.FirstOrDefault(entry =>
                    entry.TypeName == typeName && entry.Type.Assembly == typeof(FPlayer).Assembly);
                if (available == null || !IsEnabled(available.TypeName, available.AssemblyName))
                {
                    Reply(source, token, ClassicRecords.Error("Dieser Dienst ist in FivePD deaktiviert.")); return;
                }

                native = new NativeRequest { Service = service };
                _native.Add(owner, native);
                var expires = DateTime.UtcNow.AddSeconds(10);
                var serviceId = await _assistance.CallAsync(available.Type, player, () => Remove(owner, native));
                if (!IsCurrent(owner, native) || DateTime.UtcNow >= expires)
                {
                    if (serviceId != Guid.Empty) { _assistance.Cancel(ref serviceId); }
                    if (IsCurrent(owner, native))
                    {
                        Remove(owner, native);
                        Reply(source, token, ClassicRecords.Error("Der Dienst konnte nicht rechtzeitig starten."));
                    }
                    return;
                }
                if (serviceId == Guid.Empty)
                {
                    Remove(owner, native);
                    Reply(source, token, ClassicRecords.Error("Der Dienst konnte nicht starten. Prüfe Ziel und Dienstkonfiguration.")); return;
                }
                native.Id = serviceId;
                Reply(source, token, WithMessage("Hilfe wurde angefordert."));
            }
            catch (Exception error)
            {
                Cancel(owner);
                Fail(source, token, error);
            }
        }

        private bool IsEnabled(string typeName, string assemblyName)
        {
            using (var scope = _database.CreateScope())
            using (var command = scope.Connection.CreateCommand())
            {
                command.CommandText = "SELECT COUNT(*) FROM fivepd_assistance_service_type_configs " +
                    "WHERE TypeName = @Type AND AssemblyName = @Assembly AND Enabled = 1 AND Active = 1";
                ClassicRecords.Bind(command, "@Type", DbType.String, typeName);
                ClassicRecords.Bind(command, "@Assembly", DbType.String, assemblyName);
                return Convert.ToInt32(command.ExecuteScalar()) > 0;
            }
        }

        private bool IsCurrent(string owner, NativeRequest request)
        {
            NativeRequest current;
            return _native.TryGetValue(owner, out current) && ReferenceEquals(request, current);
        }

        private void Remove(string owner, NativeRequest request) { if (IsCurrent(owner, request)) { _native.Remove(owner); } }

        private void Cancel(string owner)
        {
            NativeRequest request;
            if (!_native.TryGetValue(owner, out request)) { return; }
            _native.Remove(owner);
            if (request.Id != Guid.Empty) { _assistance.Cancel(ref request.Id); }
        }

        internal void Drop(string owner)
        {
            Cancel(owner);
            _lastService.Remove(owner);
            _lastRecord.Remove(owner);
        }

        internal void Stop()
        {
            foreach (var owner in _native.Keys.ToArray()) { Cancel(owner); }
            _lastService.Clear(); _lastRecord.Clear();
        }

        private void Fail(Player source, int token, Exception error)
        {
            var now = DateTime.UtcNow;
            if (_nextErrorLog <= now)
            {
                // Do not put SQL payload, profile or connection details into the console.
                _logger.Information("Classic MDT request failed: " + error.GetType().Name);
                _nextErrorLog = now.AddSeconds(30);
            }
            Reply(source, token, ClassicRecords.Error("Classic-MDT-Anfrage fehlgeschlagen. Prüfe das Serverlog und die Datenbankrechte."));
        }

        private static JObject WithMessage(string message) { return new JObject { { "Status", true }, { "Message", message } }; }
        private static void Reply(Player source, int token, JObject data)
        {
            source.TriggerEvent("fivepd:classic:response", token, data.ToString(Formatting.None));
        }
    }
}
