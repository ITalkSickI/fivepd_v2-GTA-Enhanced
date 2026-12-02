using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Text;
using CitizenFX.Core;
using Newtonsoft.Json;
using Newtonsoft.Json.Linq;
using Cfx = CitizenFX.Core.Native.API;

namespace FivePD.EnhancedCompat
{
    public static partial class ClientCompatibility
    {
        private static readonly char[] LogWordSeparators = { ' ', '.', ',', ':', '-', '/', '\\' };
        private static readonly char[] LogLineSeparators = { ' ', '\r', '\n' };

        public static void Log(int level, string message, object[] parameters)
        {
            message = message ?? string.Empty;
            var extra = new StringBuilder();
            if (parameters != null && parameters.Length != 0)
            {
                string[] placeholders = message.Split(LogWordSeparators, StringSplitOptions.RemoveEmptyEntries)
                    .Where(word => word.StartsWith("{", StringComparison.Ordinal) &&
                        word.EndsWith("}", StringComparison.Ordinal)).ToArray();
                for (int i = 0; i < parameters.Length; i++)
                {
                    if (i >= placeholders.Length)
                    {
                        extra.AppendLine().AppendLine(Describe(parameters[i], true));
                        continue;
                    }

                    string placeholder = placeholders[i];
                    bool structured = placeholder.IndexOf('@') >= 0;
                    string value = Describe(parameters[i], structured);
                    if (structured)
                    {
                        value = string.Join(" ", value.Split(LogLineSeparators, StringSplitOptions.RemoveEmptyEntries));
                    }
                    message = message.Replace(placeholder, value);
                }
            }

            string prefix = level == 0 ? "[FivePD ^5INFO^7]: ^5" :
                level == 1 ? "[FivePD ^3WARNING^7]: ^3" : "[FivePD ^1ERROR^7]: ^1";
            Debug.WriteLine(prefix + message);
            if (extra.Length != 0)
            {
                Debug.WriteLine(extra.ToString());
            }
        }

        private static string Describe(object value, bool structured)
        {
            try
            {
                return structured ? JsonConvert.SerializeObject(value, Formatting.Indented) :
                    value == null ? "null" : value.ToString() ?? string.Empty;
            }
            catch (Exception)
            {
                return value == null ? "null" : value.GetType().FullName;
            }
        }

        public static IEnumerable<T> ExistingServices<T>(Dictionary<string, object> instances)
        {
            return instances.Values.OfType<T>().ToArray();
        }

        public static string FormatNetworkId(int id)
        {
            return id > 0 ? id.ToString(CultureInfo.InvariantCulture) : "-1";
        }

        public static void RegisterGameplayCommand(string name, Action callback, bool restricted)
        {
            Cfx.RegisterCommand(name, new Action<int, List<object>, string>((source, args, raw) => callback()), restricted);
        }

        public static void ReplayNuiBootstrap(bool bootstrapped)
        {
            if (bootstrapped)
            {
                Cfx.SendNuiMessage("{\"Event\":\"fivepd:lifecycle:serverBootstrapped\"}");
            }
        }

        public static Ped[] VehicleOccupants(Vehicle vehicle)
        {
            Ped driver = vehicle.Driver;
            Ped[] occupants = vehicle.Occupants;
            if (driver != null && !occupants.Any(ped => ped.Handle == driver.Handle))
            {
                occupants = new[] { driver }.Concat(occupants).ToArray();
            }
            return occupants.Where(ped => ped != null && ped.Handle != 0 &&
                Cfx.NetworkGetEntityIsNetworked(ped.Handle)).ToArray();
        }

        public static Vehicle[] TrafficVehicles()
        {
            Ped officer = Game.PlayerPed;
            Vehicle patrol = officer.CurrentVehicle;
            if (patrol == null)
            {
                return new Vehicle[0];
            }

            Vector3 ahead = patrol.Position + patrol.ForwardVector * 12f;
            return World.GetAllVehicles().Where(vehicle =>
            {
                if (vehicle == null || vehicle.Handle == patrol.Handle ||
                    !vehicle.IsInRangeOf(ahead, 10f) || !Cfx.NetworkGetEntityIsNetworked(vehicle.Handle))
                {
                    return false;
                }
                Ped driver = vehicle.Driver;
                return driver != null && driver.Handle != 0 && !driver.IsDead &&
                    !Cfx.IsPedAPlayer(driver.Handle) && Cfx.NetworkGetEntityIsNetworked(driver.Handle) &&
                    !CompatibilityValues.ReadState(vehicle.State, "FivePD:Vehicle:Stopped", false);
            }).OrderBy(vehicle => vehicle.Position.DistanceToSquared(ahead)).ToArray();
        }

        private struct LocationHint
        {
            public Vector3 Position;
            public float DistanceSquared;
            public string Text;
        }

        private static LocationHint[] _locationHints = new LocationHint[0];

        public static void SetLocationHints(string json)
        {
            var hints = new List<LocationHint>();
            if (!string.IsNullOrEmpty(json) && json != "null")
            {
                foreach (JToken item in JArray.Parse(json))
                {
                    JToken position = item["Position"];
                    if (position == null || position.Type != JTokenType.Object)
                    {
                        continue;
                    }
                    int type = (int)item["Type"];
                    string text = type == 0 ? "FivePD: B - MDT" :
                        type == 2 ? "FivePD: F11 - Loadout" : type == 3 ? "FivePD: F10 - Vehicle selector" : null;
                    if (text != null)
                    {
                        hints.Add(new LocationHint
                        {
                            Position = new Vector3((float)position["X"], (float)position["Y"], (float)position["Z"]),
                            DistanceSquared = type == 0 ? 9f : 25f,
                            Text = text,
                        });
                    }
                }
            }
            _locationHints = hints.ToArray();
        }

        public static void ShowLocationHint()
        {
            if (_locationHints.Length == 0 || Cfx.IsNuiFocused())
            {
                return;
            }
            var ped = Game.PlayerPed;
            if (ped == null || ped.Handle == 0)
            {
                return;
            }
            var position = ped.Position;
            string text = null;
            float closest = float.MaxValue;
            foreach (LocationHint hint in _locationHints)
            {
                float distance = position.DistanceToSquared(hint.Position);
                if (distance <= hint.DistanceSquared && distance < closest)
                {
                    closest = distance;
                    text = hint.Text;
                }
            }
            if (text != null)
            {
                Cfx.BeginTextCommandDisplayHelp("STRING");
                Cfx.AddTextComponentSubstringPlayerName(text);
                Cfx.EndTextCommandDisplayHelp(0, false, false, -1);
            }
        }

        private const string CuffAnimation = "mp_arresting";

        public static async void ApplyHandcuffs(int ped, bool cuffed)
        {
            if (!Cfx.DoesEntityExist(ped) || !Cfx.NetworkHasControlOfEntity(ped))
            {
                return;
            }
            Cfx.SetEnableHandcuffs(ped, cuffed);
            if (!cuffed)
            {
                Cfx.StopAnimTask(ped, CuffAnimation, "idle", 2f);
                return;
            }

            int netId = Cfx.NetworkGetNetworkIdFromEntity(ped);
            int started = Cfx.GetGameTimer();
            Cfx.RequestAnimDict(CuffAnimation);
            while (!Cfx.HasAnimDictLoaded(CuffAnimation) && unchecked(Cfx.GetGameTimer() - started) < 2000)
            {
                await BaseScript.Delay(25);
            }
            if (Cfx.HasAnimDictLoaded(CuffAnimation) && Cfx.DoesEntityExist(ped) &&
                Cfx.NetworkHasControlOfEntity(ped) && Cfx.NetworkGetNetworkIdFromEntity(ped) == netId &&
                Cfx.IsPedCuffed(ped) && !Cfx.IsPedInAnyVehicle(ped, false))
            {
                // Loop the upper-body pose without replacing the NPC's movement task.
                Cfx.TaskPlayAnim(ped, CuffAnimation, "idle", 4f, -4f, -1, 49, 0f, false, false, false);
            }
        }

        public static Action<IDictionary<string, object>, CallbackDelegate> BindMenuInput<T>(
            Action<T, CallbackDelegate> handler)
        {
            return (body, reply) =>
            {
                object raw;
                if (body != null && body.TryGetValue("value", out raw))
                {
                    if (raw is T)
                    {
                        handler((T)raw, reply);
                        return;
                    }

                    // MessagePack can box JSON integers as a smaller or wider integral CLR type.
                    int index;
                    if (typeof(T) == typeof(int) && raw is IConvertible && int.TryParse(
                        Convert.ToString(raw, CultureInfo.InvariantCulture), NumberStyles.Integer,
                        CultureInfo.InvariantCulture, out index))
                    {
                        handler((T)(object)index, reply);
                        return;
                    }
                }

                reply(false);
            };
        }
    }
}
