using System;
using System.Collections.Generic;
using System.Linq;
using CitizenFX.Core;
using CitizenFX.Core.Native;
using Newtonsoft.Json;

namespace FivePD.IA.LegacyPatrol
{
    public class PatrolPoint
    {
        public PatrolPoint() { X = float.NaN; Y = float.NaN; Z = float.NaN; }
        public string Name { get; set; }
        public float X { get; set; }
        public float Y { get; set; }
        public float Z { get; set; }
        public float Heading { get; set; }
        internal Vector3 Coords { get { return new Vector3(X, Y, Z); } }
        internal bool IsValid
        {
            get { return Math.Abs(X) < 10000f && Math.Abs(Y) < 10000f && Z > -200f && Z < 3000f && Math.Abs(Heading) <= 360f; }
        }
    }

    public sealed class GarageSlot : PatrolPoint
    {
        public string Model { get; set; }
        public string Type { get; set; }
        public int Livery { get; set; }
        public List<int> Extras { get; set; }
    }

    public sealed class PatrolLayout
    {
        private static PatrolLayout _loaded;
        public bool StationBlips { get; set; }
        public bool StationTeleport { get; set; }
        public PatrolPoint SpawnOnJoin { get; set; }
        public List<PatrolPoint> Stations { get; set; }
        public List<PatrolPoint> Jails { get; set; }
        public List<GarageSlot> Garages { get; set; }

        internal static PatrolLayout Load()
        {
            if (_loaded == null)
            {
                string json = API.LoadResourceFile(API.GetCurrentResourceName(), "LegacyPatrol/layout.json");
                _loaded = Parse(json);
            }
            return _loaded;
        }

        public static PatrolLayout Parse(string json)
        {
            var value = string.IsNullOrWhiteSpace(json) ? new PatrolLayout() :
                JsonConvert.DeserializeObject<PatrolLayout>(json) ?? new PatrolLayout();
            value.Stations = Points(value.Stations).Where(point => !string.IsNullOrWhiteSpace(point.Name)).ToList();
            value.Jails = Points(value.Jails).ToList();
            value.Garages = (value.Garages ?? new List<GarageSlot>()).Where(slot =>
                slot != null && slot.IsValid && !string.IsNullOrWhiteSpace(slot.Model) && slot.Model.Length <= 48 &&
                (slot.Type == "automobile" || slot.Type == "bike" || slot.Type == "heli" || slot.Type == "boat"))
                .Take(32).ToList();
            if (value.SpawnOnJoin != null && !value.SpawnOnJoin.IsValid) { value.SpawnOnJoin = null; }
            return value;
        }

        private static IEnumerable<PatrolPoint> Points(List<PatrolPoint> points)
        {
            return (points ?? new List<PatrolPoint>()).Where(point => point != null && point.IsValid).Take(64);
        }
    }
}
