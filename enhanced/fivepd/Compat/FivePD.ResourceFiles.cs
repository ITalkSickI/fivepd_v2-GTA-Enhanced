using System;
using System.Collections;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Globalization;
using System.Reflection;
using System.Text;
using CitizenFX.Core;
using CitizenFX.Core.Native;
using FivePD.Server.EntityWrappers;
using FivePD.Server.EntityWrappers.PedWrapper;
using FivePD.Server.EntityWrappers.VehicleWrapper;
using FivePD.Server.Interfaces;
using FivePD.Server.Interfaces.TrafficStopInterfaces;
using FivePD.Server.Models;
using FivePD.Server.Services.VariableData;
using Newtonsoft.Json;
using Newtonsoft.Json.Linq;
using Serilog;
using YamlDotNet.Core;
using YamlDotNet.Serialization;

namespace FivePD.EnhancedCompat
{
    public static class ResourceFiles
    {
        private const string GeneralConfigPath = "/Config/general";

        private sealed class ResourceAddon : AddonDefinition
        {
            public IList<string> AssemblyNames { get; set; }
        }

        public static string FormatSqlDefault(object value)
        {
            return Convert.ToString(value, CultureInfo.InvariantCulture);
        }

        public static void SetReplicatedState(StateBag state, string key, object value)
        {
            if (state != null)
            {
                state.Set(key, value, true);
            }
        }

        public static void InitializeReplicatedState(StateBag state, string key, object value)
        {
            if (state != null && value != null && (object)state.Get(key) == null)
            {
                state.Set(key, value, true);
            }
        }

        public sealed class VehicleAlert
        {
            public int VehicleNetworkId { get; set; }
            public int DriverPedNetworkId { get; set; }
            public bool CreateTrafficStopInstance { get; set; }
        }

        public static void HandleVehicleAlert(Player player, string json, IPedStorageService peds,
            IVehicleStorageService vehicles, ITrafficStopService trafficStops, IPedBehaviorService behavior)
        {
            if (player == null || string.IsNullOrEmpty(json) || json.Length > 8192)
            {
                return;
            }

            VehicleAlert request;
            try
            {
                request = JsonConvert.DeserializeObject<VehicleAlert>(json);
            }
            catch (JsonException)
            {
                return;
            }

            if (request == null || request.VehicleNetworkId <= 0 || request.DriverPedNetworkId <= 0)
            {
                return;
            }

            Ped officer = player.Character;
            var fPlayer = FPlayer.FromPlayer(player);
            if (officer == null || officer.Handle == 0 || fPlayer == null || !fPlayer.IsOnDuty || fPlayer.Unit == null)
            {
                return;
            }

            var vehicle = Entity.FromNetworkId(request.VehicleNetworkId) as Vehicle;
            var driver = Entity.FromNetworkId(request.DriverPedNetworkId) as Ped;
            if (vehicle == null || driver == null || !API.DoesEntityExist(vehicle.Handle) ||
                !API.DoesEntityExist(driver.Handle) || API.IsPedAPlayer(driver.Handle) ||
                API.GetPedInVehicleSeat(vehicle.Handle, -1) != driver.Handle ||
                API.GetEntityRoutingBucket(officer.Handle) != API.GetEntityRoutingBucket(vehicle.Handle) ||
                vehicle.Position.DistanceToSquared(officer.Position) > 1600f)
            {
                return;
            }

            var fVehicle = vehicles.TryGetVehicle(vehicle.NetworkId);
            var fDriver = peds.TryGetPed(driver.NetworkId);
            if (fVehicle == null || fDriver == null || fVehicle.Stopped.Value || fDriver.Properties.IsDead)
            {
                return;
            }

            if (request.CreateTrafficStopInstance && fPlayer.Unit.TrafficStop == null && fPlayer.Unit.Callout == null &&
                trafficStops.GenerateTrafficStop(fPlayer.Unit, fVehicle) == null)
            {
                return;
            }

            fVehicle.Stopped.Value = true;
            behavior.StartBehavior(fPlayer, fDriver);
        }

        public static int ParseNetworkId(string text)
        {
            int id;
            return int.TryParse(text, NumberStyles.None, CultureInfo.InvariantCulture, out id) && id > 0 ? id : -1;
        }

        public static bool InvalidNetworkId(string text, string sentinel)
        {
            return ParseNetworkId(text) <= 0;
        }

        public static int? AreaDepartmentId(int departmentId)
        {
            return departmentId;
        }

        public static DepartmentAreaCoordinate InDepartmentArea(DepartmentAreaCoordinate coordinate, int departmentId)
        {
            return coordinate != null && coordinate.DepartmentId == departmentId ? coordinate : null;
        }

        public static bool HasPedData(ConcurrentDictionary<int, FPed> peds, int networkId)
        {
            FPed existing;
            return peds.TryGetValue(networkId, out existing) && (existing.HasGeneratedData.Value ||
                (existing.GetUnderlyingPed != null && API.IsPedAPlayer(existing.GetUnderlyingPed.Handle)));
        }

        public static bool HasVehicleData(ConcurrentDictionary<int, FVehicle> vehicles, int networkId)
        {
            FVehicle existing;
            return vehicles.TryGetValue(networkId, out existing) && existing.HasGeneratedData.Value;
        }

        public static string GetFeedbackWebhook()
        {
            var endpoint = API.GetConvar("fivepd_feedbackWebhook", string.Empty);
            return endpoint.StartsWith("https://discord.com/api/webhooks/", StringComparison.Ordinal)
                ? endpoint : string.Empty;
        }

        public static void DeleteEntities(object entities)
        {
            foreach (object entity in (IEnumerable)entities)
            {
                API.DeleteEntity(Convert.ToInt32(entity, CultureInfo.InvariantCulture));
            }
        }

        public static string ReadRequestId(IDictionary<string, object> request)
        {
            if (request != null)
            {
                foreach (var member in request)
                {
                    if (string.Equals(member.Key, "Id", StringComparison.OrdinalIgnoreCase))
                    {
                        return member.Value as string;
                    }
                }
            }
            return null;
        }

        public static bool IsBuiltInReportService(object service)
        {
            Type type = service.GetType();
            return type == typeof(ArrestReportService) || type == typeof(IncidentReportService) ||
                type == typeof(PedTicketService) || type == typeof(PedWarningService);
        }

        public static string FormatFeedback(string request)
        {
            JObject feedback = JObject.Parse(request);
            return "\n**" + feedback["Name"] + "**\n" + feedback["Message"] +
                "\n\n*NUI*\n```" + JsonConvert.SerializeObject(feedback["NuiErrors"]) + "```";
        }

        public static bool IsClientConfigPath(string path)
        {
            // Only the canonical general request takes FivePD's Database-redaction branch.
            return path == GeneralConfigPath || path == "/Config/items";
        }

        public static Tuple<bool, string> ReadConfigFile(string path)
        {
            string relative = ResourcePath((path ?? string.Empty).TrimStart('/'));
            if (relative == null || !relative.StartsWith("Config/", StringComparison.Ordinal))
            {
                return Tuple.Create(false, (string)null);
            }

            string resource = API.GetCurrentResourceName();
            if (relative.EndsWith(".txt", StringComparison.Ordinal))
            {
                return Tuple.Create(false, API.LoadResourceFile(resource, relative));
            }

            string json = API.LoadResourceFile(resource, relative + ".json");
            if (!string.IsNullOrWhiteSpace(json))
            {
                return Tuple.Create(true, json);
            }

            string yaml = API.LoadResourceFile(resource, relative + ".yaml");
            return Tuple.Create(false, yaml ?? json);
        }

        public static Tuple<T, Exception> LoadTypedConfig<T>(
            ConcurrentDictionary<string, object> cache, string path, bool useCache)
        {
            object cached;
            if (useCache && cache.TryGetValue(path, out cached) && cached is T)
            {
                return Tuple.Create((T)cached, (Exception)null);
            }

            Tuple<bool, string> file = ReadConfigFile(path);
            if (file.Item2 == null)
            {
                return ConfigFailure<T>(path, "file could not be read; check that it is installed in this resource");
            }
            if (string.IsNullOrWhiteSpace(file.Item2))
            {
                return ConfigFailure<T>(path, "file is empty");
            }

            T value;
            try
            {
                value = file.Item1
                    ? JsonConvert.DeserializeObject<T>(file.Item2)
                    : new DeserializerBuilder().IgnoreUnmatchedProperties()
                        .Build().Deserialize<T>(file.Item2);
            }
            catch (Exception exception)
            {
                // Parser exceptions may contain values from the config, including passwords.
                return ConfigFailure<T>(path, DescribeParseFailure(exception, file.Item1));
            }

            if (ReferenceEquals(value, null))
            {
                return ConfigFailure<T>(path, "file contains no configuration object");
            }
            if (useCache)
            {
                cache[path] = value;
            }
            return Tuple.Create(value, (Exception)null);
        }

        private static Tuple<T, Exception> ConfigFailure<T>(string path, string reason)
        {
            var error = new InvalidOperationException("FivePD config " + path + ": " + reason + ".");
            if (path == GeneralConfigPath)
            {
                throw error;
            }
            return Tuple.Create(Activator.CreateInstance<T>(), (Exception)error);
        }

        private static string DescribeParseFailure(Exception exception, bool isJson)
        {
            string reason = (isJson ? "JSON" : "YAML") + " parser failed (" + exception.GetType().Name;
            Exception cause = exception.GetBaseException();
            if (!ReferenceEquals(cause, exception))
            {
                reason += ", cause: " + cause.GetType().Name;
            }
            reason += ")";

            YamlException yaml = exception as YamlException;
            if (yaml != null && yaml.Start.Line > 0)
            {
                return reason + " at line " + yaml.Start.Line + ", column " + yaml.Start.Column;
            }

            JsonReaderException json = exception as JsonReaderException;
            if (json != null && json.LineNumber > 0)
            {
                return reason + " at line " + json.LineNumber + ", column " + json.LinePosition;
            }
            return reason;
        }

        public static IEnumerable<AddonDefinition> GetAddons(ILogger logger)
        {
            string resource = API.GetCurrentResourceName();
            var addons = new List<AddonDefinition>();
            foreach (string path in ManifestPaths(resource, "fivepd_addon"))
            {
                try
                {
                    if (!path.StartsWith("Libraries/Addons/", StringComparison.Ordinal))
                    {
                        throw new FormatException("Add-on metadata must be under Libraries/Addons.");
                    }

                    string folder = path.Substring(0, path.LastIndexOf('/'));
                    string name = folder.Substring(folder.LastIndexOf('/') + 1);
                    string content = API.LoadResourceFile(resource, path);
                    if (string.IsNullOrWhiteSpace(content))
                    {
                        throw new FormatException("Add-on metadata is missing or empty.");
                    }

                    AddonMetadata metadata;
                    if (path.EndsWith(".json", StringComparison.OrdinalIgnoreCase))
                    {
                        metadata = JsonConvert.DeserializeObject<AddonMetadata>(content);
                    }
                    else if (path.EndsWith(".yaml", StringComparison.OrdinalIgnoreCase) ||
                             path.EndsWith(".yml", StringComparison.OrdinalIgnoreCase))
                    {
                        metadata = new DeserializerBuilder().IgnoreUnmatchedProperties()
                            .Build().Deserialize<AddonMetadata>(content);
                    }
                    else
                    {
                        throw new FormatException("Add-on metadata must be JSON or YAML.");
                    }

                    if (metadata == null)
                    {
                        throw new FormatException("Add-on metadata has no object.");
                    }

                    var addon = new ResourceAddon
                    {
                        Name = name,
                        FriendlyName = metadata.FriendlyName,
                        Version = metadata.Version,
                        FriendlyVersion = metadata.FriendlyVersion,
                        IsInternal = true,
                        Assemblies = new List<byte[]>(),
                        AssemblyNames = metadata.Assemblies ?? new List<string>(),
                        Files = new Dictionary<string, string>(StringComparer.Ordinal)
                    };
                    foreach (string file in metadata.Files ?? new List<string>())
                    {
                        string relative = ResourcePath(file);
                        if (relative == null)
                        {
                            logger.Warning("Invalid add-on file path {File} in {Addon}", file, name);
                            continue;
                        }

                        string text = API.LoadResourceFile(resource, folder + "/" + relative);
                        addon.Files[file] = text ?? string.Empty;
                        if (text == null)
                        {
                            logger.Warning("Add-on file {File} was not found in {Addon}", file, name);
                        }
                    }

                    addons.Add(addon);
                }
                catch (Exception exception)
                {
                    logger.Warning("Could not read add-on metadata {Path}: {Error}", path, exception.Message);
                }
            }

            logger.Information("Found {Count} manifest-declared addons", addons.Count);
            return addons;
        }

        public static void RegisterAssemblies(
            Dictionary<Assembly, AddonDefinition> definitions,
            List<AddonDefinition> addons,
            ILogger logger)
        {
            foreach (AddonDefinition definition in addons)
            {
                var addon = (ResourceAddon)definition;
                foreach (string file in addon.AssemblyNames)
                {
                    try
                    {
                        string name = GetAssemblyName(file);
                        Assembly assembly = Assembly.Load(name);
                        assembly.GetTypes();
                        if (definitions.ContainsKey(assembly))
                        {
                            logger.Warning("Duplicate add-on assembly {Assembly} in {Addon}", file, addon.Name);
                            continue;
                        }

                        definitions.Add(assembly, addon);
                        logger.Information("Registered addon {Addon} assembly {Assembly}", addon.Name, name);
                    }
                    catch (Exception exception)
                    {
                        logger.Warning(
                            "Could not load {Assembly} for {Addon}: {Error}",
                            file, addon.Name, exception.Message);
                    }
                }
            }
        }

        public static void LoadLocalizations(
            Dictionary<string, string> available,
            Dictionary<string, string> cache,
            ILogger logger)
        {
            string resource = API.GetCurrentResourceName();
            foreach (string path in ManifestPaths(resource, "fivepd_localization"))
            {
                if (!path.StartsWith("Localizations/", StringComparison.Ordinal) ||
                    !path.EndsWith(".json", StringComparison.Ordinal))
                {
                    continue;
                }

                try
                {
                    string content = API.LoadResourceFile(resource, path);
                    string title = (string)JObject.Parse(content)["TITLE"];
                    if (string.IsNullOrWhiteSpace(title))
                    {
                        throw new FormatException("Localization TITLE is missing.");
                    }

                    int start = path.LastIndexOf('/') + 1;
                    string language = path.Substring(start, path.Length - start - ".json".Length);
                    available[language] = title;
                    cache[language] = content;
                }
                catch (Exception exception)
                {
                    logger.Warning("Could not load localization {Path}: {Error}", path, exception.Message);
                }
            }
        }

        public static string GetLocalizationPayload(Dictionary<string, string> cache, string locale, string defaultLanguage)
        {
            string preferred = FindLocalization(cache, locale);
            if (preferred != null)
            {
                return preferred;
            }

            // A client expects JSON. The bootstrap still independently validates that the configured default exists.
            return FindLocalization(cache, defaultLanguage) ?? "{}";
        }

        private static string FindLocalization(Dictionary<string, string> cache, string locale)
        {
            if (string.IsNullOrWhiteSpace(locale))
            {
                return null;
            }

            locale = locale.Trim();
            string payload;
            if (cache.TryGetValue(locale, out payload) && !string.IsNullOrWhiteSpace(payload))
            {
                return payload;
            }

            foreach (var entry in cache)
            {
                if (string.Equals(entry.Key, locale, StringComparison.OrdinalIgnoreCase) &&
                    !string.IsNullOrWhiteSpace(entry.Value))
                {
                    return entry.Value;
                }
            }
            return null;
        }

        public static bool ValidateEula(out string message)
        {
            const string path = "eula.txt";
            string resource = API.GetCurrentResourceName();
            string text = API.LoadResourceFile(resource, path);
            if (text != null)
            {
                foreach (string line in text.Split('\n'))
                {
                    if (string.Equals(line.Trim(), "EULA: TRUE", StringComparison.OrdinalIgnoreCase))
                    {
                        message = string.Empty;
                        return true;
                    }
                }
            }
            else
            {
                const string template =
                    "By changing the below setting to TRUE, you acknowledge that you have read and understood our EULA.\n\nEULA: FALSE\n";
                API.SaveResourceFile(resource, path, template, Encoding.UTF8.GetByteCount(template));
            }

            message = "After reading and accepting the FivePD EULA, set EULA: TRUE in eula.txt and restart fivepd.";
            return false;
        }

        private static IEnumerable<string> ManifestPaths(string resource, string key)
        {
            int count = API.GetNumResourceMetadata(resource, key);
            var seen = new HashSet<string>(StringComparer.Ordinal);
            for (int index = 0; index < count; index++)
            {
                string path = ResourcePath(API.GetResourceMetadata(resource, key, index));
                if (path != null && seen.Add(path))
                {
                    yield return path;
                }
            }
        }

        private static string ResourcePath(string path)
        {
            if (string.IsNullOrWhiteSpace(path) || path.IndexOfAny(new[] { ':', '\0' }) >= 0)
            {
                return null;
            }

            path = path.Replace('\\', '/');
            foreach (string part in path.Split('/'))
            {
                if (part.Length == 0 || part == "." || part == "..")
                {
                    return null;
                }
            }

            return path;
        }

        private static string GetAssemblyName(string file)
        {
            if (file == null || !file.EndsWith(".dll", StringComparison.OrdinalIgnoreCase))
            {
                throw new FormatException("Expected an assembly filename ending in .dll.");
            }

            string name = file.Substring(0, file.Length - ".dll".Length);
            if (name.Length == 0 || name[0] == '.')
            {
                throw new FormatException("Assembly name is empty or invalid.");
            }

            foreach (char character in name)
            {
                if (!char.IsLetterOrDigit(character) && character != '.' &&
                    character != '_' && character != '-')
                {
                    throw new FormatException("Expected a simple assembly filename.");
                }
            }

            return name;
        }
    }
}
