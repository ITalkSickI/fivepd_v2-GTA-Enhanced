using System;
using System.Collections.Generic;
using System.Linq;
using System.Text.RegularExpressions;
using CitizenFX.Core.Native;
using Newtonsoft.Json;

namespace FivePD.IA.LegacyPatrol
{
    public sealed class ClassicPatrolCatalog
    {
        public class Restricted
        {
            public bool IsAvailableForEveryone { get; set; }
            public bool UseRanks { get; set; }
            public List<string> AvailableForRanks { get; set; }
            public List<int> AvailableForDepartments { get; set; }
        }

        public sealed class Vehicle : Restricted
        {
            public string Name { get; set; }
            [JsonProperty("vehicle")]
            public string Model { get; set; }
        }

        private sealed class VehicleList { public List<Vehicle> Police { get; set; } }

        public sealed class Loadout : Restricted
        {
            [JsonIgnore]
            public string Name { get; set; }
            public List<Weapon> Weapons { get; set; }
        }

        public sealed class Weapon
        {
            [JsonProperty("weapon")]
            public string Model { get; set; }
            public int Ammo { get; set; }
            public List<string> Components { get; set; }
        }

        public sealed class Question
        {
            [JsonProperty("question")]
            public string Prompt { get; set; }
            public List<string> Answers { get; set; }
        }

        public sealed class QuestionsGroup
        {
            public string Title { get; set; }
            public List<Question> Questions { get; set; }
        }

        public List<Vehicle> Vehicles { get; private set; }
        public List<Loadout> Loadouts { get; private set; }
        public List<QuestionsGroup> Groups { get; private set; }
        private Dictionary<int, int> _departments;
        private static ClassicPatrolCatalog _loaded;

        internal static ClassicPatrolCatalog Load()
        {
            if (_loaded != null) { return _loaded; }
            var resource = API.GetCurrentResourceName();
            var directory = "LegacyPatrol/stock/";
            _loaded = Parse(API.LoadResourceFile(resource, directory + "vehicles.json"),
                API.LoadResourceFile(resource, directory + "loadouts.json"), API.LoadResourceFile(resource, directory + "questions.json"),
                API.LoadResourceFile(resource, directory + "department-map.json"));
            return _loaded;
        }

        public static ClassicPatrolCatalog Parse(string vehicles, string loadouts, string questions, string departments)
        {
            var catalog = new ClassicPatrolCatalog();
            var source = Read<VehicleList>(vehicles);
            catalog.Vehicles = (source == null || source.Police == null ? new List<Vehicle>() : source.Police)
                .Where(entry => entry != null && Label(entry.Name) && Key(entry.Model, "^[A-Za-z0-9_]{1,48}$")).Take(64).ToList();
            catalog.Loadouts = (Read<Dictionary<string, Loadout>>(loadouts) ?? new Dictionary<string, Loadout>())
                .Where(entry => Label(entry.Key) && entry.Value != null && entry.Value.Weapons != null).Take(32).Select(entry =>
                {
                    var loadout = entry.Value;
                    loadout.Name = entry.Key;
                    loadout.Weapons = loadout.Weapons.Where(weapon => weapon != null && weapon.Ammo >= 0 && weapon.Ammo <= 10000 &&
                        Key(weapon.Model, "^WEAPON_[A-Z0-9_]{1,48}$")).Take(12).ToList();
                    foreach (var weapon in loadout.Weapons)
                    {
                        weapon.Components = (weapon.Components ?? new List<string>())
                            .Where(component => Key(component, "^COMPONENT_[A-Z0-9_]{1,64}$")).Distinct().Take(12).ToList();
                    }
                    return loadout;
                }).Where(entry => entry.Weapons.Count > 0).ToList();
            catalog.Groups = (Read<List<QuestionsGroup>>(questions) ?? new List<QuestionsGroup>())
                .Where(group => group != null && Label(group.Title) && group.Questions != null).Take(20).Select(group =>
                {
                    group.Questions = group.Questions.Where(question => question != null && Label(question.Prompt) && question.Answers != null)
                        .Take(20).Select(question => { question.Answers = question.Answers.Where(Label).Take(16).ToList(); return question; })
                        .Where(question => question.Answers.Count != 0).ToList();
                    return group;
                }).Where(group => group.Questions.Count > 0).ToList();
            catalog._departments = Read<Dictionary<int, int>>(departments) ?? new Dictionary<int, int>();
            return catalog;
        }

        // Old numeric department IDs are from the 1.5 database. Never assume they
        // mean the same department in a different schema or enable them on mismatch.
        public bool Allows(Restricted entry, int department, string rank)
        {
            if (entry == null || department <= 0) { return false; }
            if (entry.IsAvailableForEveryone) { return true; }
            if (entry.UseRanks)
            {
                return !string.IsNullOrWhiteSpace(rank) && entry.AvailableForRanks != null &&
                    entry.AvailableForRanks.Any(value => string.Equals(value, rank, StringComparison.OrdinalIgnoreCase));
            }
            if (entry.AvailableForDepartments == null) { return false; }
            return entry.AvailableForDepartments.Any(legacy =>
            {
                int current;
                return legacy > 0 && _departments.TryGetValue(legacy, out current) && current == department;
            });
        }

        private static bool Label(string value) { return !string.IsNullOrWhiteSpace(value) && value.Length <= 200; }
        private static bool Key(string value, string pattern) { return value != null && value.Length <= 77 && Regex.IsMatch(value, pattern); }

        private static T Read<T>(string text) where T : class
        {
            if (string.IsNullOrWhiteSpace(text)) { return null; }
            try { return JsonConvert.DeserializeObject<T>(text, ClassicMdt.JsonSettings); }
            catch (JsonException) { return null; }
        }
    }
}
