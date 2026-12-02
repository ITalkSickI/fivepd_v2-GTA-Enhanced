using System;
using System.Collections.Generic;
using System.Linq;
using CitizenFX.Core;
using CitizenFX.Core.Native;
using FivePD.Server.EntityWrappers;
using FivePD.Server.Interfaces;

namespace FivePD.IA.LegacyPatrol
{
    internal static class LegacyResponses
    {
        private enum Service { Fire, Air, Mechanic, Prison, Animal }
        private static readonly string[] Labels = { "Fire department", "Air ambulance", "Mechanic", "Prisoner transport", "Animal control" };
        private static readonly string[] Models = { "firetruk", "polmav", "utillitruck3", "police", "bison" };
        private static readonly string[] Animals =
        {
            "a_c_boar", "a_c_cat_01", "a_c_chickenhawk", "a_c_chimp", "a_c_chop", "a_c_cormorant", "a_c_cow",
            "a_c_coyote", "a_c_crow", "a_c_deer", "a_c_hen", "a_c_husky", "a_c_mtlion", "a_c_pig", "a_c_pigeon",
            "a_c_poodle", "a_c_pug", "a_c_rabbit_01", "a_c_rat", "a_c_retriever", "a_c_rhesus", "a_c_rottweiler",
            "a_c_seagull", "a_c_shepherd", "a_c_westy"
        };

        private sealed class Response
        {
            internal Service Type;
            internal PatrolScene Scene;
            internal int Vehicle;
            internal int Driver;
            internal int Bucket;
            internal int Officer;
            internal TrackedEntity Target;
            internal Vector3 Position;
            internal DateTime Until;
            internal bool Finished;
        }

        private static readonly Dictionary<string, Response> Active = new Dictionary<string, Response>();
        private static readonly Dictionary<string, DateTime> LastRequest = new Dictionary<string, DateTime>();

        internal static List<string> Names() { return Labels.ToList(); }

        internal static bool AnyActive(string owner) { return owner != null && Active.ContainsKey(owner); }

        internal static bool IsActive(string owner, int index)
        {
            Response response;
            return owner != null && Active.TryGetValue(owner, out response) && (int)response.Type == index;
        }

        internal static string Request(FPlayer player, Ped officer, int index, IEntityService entities, Ped detainee)
        {
            if (index < 0 || index >= Labels.Length) { return "Unknown assistance service."; }
            string key = player.NetId;
            if (Active.ContainsKey(key) || Active.Count >= 12) { return "An assistance unit is already active or the services are busy."; }
            var now = DateTime.UtcNow;
            DateTime last;
            if (LastRequest.TryGetValue(key, out last) && now - last < TimeSpan.FromSeconds(30)) { return "Please wait before requesting another unit."; }
            var type = (Service)index;
            int bucket = API.GetEntityRoutingBucket(officer.Handle);
            Entity target = null;
            if (type == Service.Mechanic)
            {
                int current = API.GetVehiclePedIsIn(officer.Handle, false);
                if (current != 0 && API.GetPedInVehicleSeat(current, -1) == officer.Handle) { target = new Vehicle(current); }
                else
                {
                    target = entities.GetVehiclesInRangeOfEntity(officer, 400f)
                        .Where(vehicle => API.GetEntityRoutingBucket(vehicle.Handle) == bucket && !TrackedEntity.HasPlayerOccupant(vehicle.Handle))
                        .OrderBy(vehicle => vehicle.Position.DistanceToSquared(officer.Position)).FirstOrDefault();
                }
            }
            else if (type == Service.Prison) { target = detainee; }
            else
            {
                var animals = new HashSet<int>(Animals.Select(API.GetHashKey));
                bool animal = type == Service.Animal;
                target = entities.GetPedsInRangeOfEntity(officer, 2500f).Where(ped => !API.IsPedAPlayer(ped.Handle) &&
                    API.GetEntityRoutingBucket(ped.Handle) == bucket && API.GetEntityHealth(ped.Handle) <= 0 &&
                    animals.Contains(API.GetEntityModel(ped.Handle)) == animal)
                    .OrderBy(ped => ped.Position.DistanceToSquared(officer.Position)).FirstOrDefault();
            }
            if (target == null || target.NetworkId <= 0) { return "No eligible target for " + Labels[index].ToLowerInvariant() + " is nearby."; }

            var destination = target.Position;
            float heading = officer.Heading;
            double radians = heading * Math.PI / 180d;
            bool air = type == Service.Air;
            var spawn = officer.Position + new Vector3((float)Math.Sin(radians) * 55f, -(float)Math.Cos(radians) * 55f, air ? 24f : 0f);
            var scene = new PatrolScene(bucket);
            LastRequest[key] = now;
            try
            {
                int vehicle = scene.Vehicle(Models[index], air ? "heli" : "automobile", spawn, heading);
                var vehicleEntity = new Vehicle(vehicle);
                PatrolPresentation.ResponseDestination(vehicle, destination, air);
                string driverModel = air ? "s_m_m_pilot_02" : type == Service.Fire ? "s_m_y_fireman_01" :
                    type == Service.Prison ? "s_m_y_cop_01" : "s_m_y_xmech_01";
                int driver = scene.Ped(driverModel, spawn + new Vector3(1f, 0f, 0f), heading,
                    air ? "aircrew" : "response", vehicleEntity.NetworkId);
                Active.Add(key, new Response
                {
                    Type = type, Scene = scene, Vehicle = vehicle, Driver = driver, Bucket = bucket, Officer = officer.Handle,
                    Target = new TrackedEntity(target.Handle, target.NetworkId, type == Service.Mechanic), Position = destination,
                    Until = now.AddSeconds(115)
                });
                return Labels[index] + " dispatched to the target location.";
            }
            catch (Exception)
            {
                scene.Cleanup();
                return "FiveM could not dispatch " + Labels[index].ToLowerInvariant() + ".";
            }
        }

        internal static void Tick(ICfxService cfx)
        {
            var now = DateTime.UtcNow;
            foreach (var key in LastRequest.Where(entry => now - entry.Value > TimeSpan.FromMinutes(5)).Select(entry => entry.Key).ToArray())
            {
                LastRequest.Remove(key);
            }
            foreach (var entry in Active.ToArray())
            {
                var response = entry.Value;
                if (now >= response.Until || !API.DoesEntityExist(response.Vehicle) || !API.DoesEntityExist(response.Driver) ||
                    (!response.Finished && !response.Target.Exists()) || !API.DoesEntityExist(response.Officer))
                {
                    Cancel(entry.Key);
                    continue;
                }
                if (response.Finished) { continue; }

                // Require the dispatched driver to be in its own vehicle before service is performed.
                if (API.GetPedInVehicleSeat(response.Vehicle, -1) != response.Driver) { continue; }
                float radius = response.Type == Service.Air ? 34f : 22f;
                if (API.GetEntityCoords(response.Vehicle).DistanceToSquared(response.Position) > radius * radius) { continue; }
                int target = response.Target.Handle;
                if (API.GetEntityRoutingBucket(target) != response.Bucket ||
                    API.GetEntityCoords(target).DistanceToSquared(response.Position) > 1600f ||
                    API.GetEntityRoutingBucket(response.Officer) != response.Bucket ||
                    API.GetEntityCoords(response.Officer).DistanceToSquared(response.Position) > 10000f) { Cancel(entry.Key); continue; }

                if (response.Type == Service.Fire || response.Type == Service.Air)
                {
                    if (!API.IsPedAPlayer(target) && API.GetEntityHealth(target) <= 0) { cfx.ResurrectPed(response.Target.NetId); }
                }
                else if (response.Type == Service.Mechanic)
                {
                    var owner = new Vehicle(target).Owner;
                    if (owner != null) { owner.TriggerEvent("fivepd:legacy:repair", response.Target.NetId); }
                }
                else if (response.Type == Service.Animal)
                {
                    if (!API.IsPedAPlayer(target) && API.GetEntityHealth(target) <= 0) { API.DeleteEntity(target); }
                }
                else if (!API.IsPedAPlayer(target) && API.GetEntityHealth(target) > 0)
                {
                    bool detained;
                    object state = new Ped(target).State.Get("FivePD:Ped:Detained");
                    detained = state is bool && (bool)state;
                    if (detained && API.GetPedInVehicleSeat(response.Vehicle, 0) == 0)
                    {
                        API.SetPedIntoVehicle(target, response.Vehicle, 0);
                    }
                }

                response.Finished = true;
                response.Until = now.AddSeconds(12);
                PatrolPresentation.Actor(response.Driver, "depart", API.NetworkGetNetworkIdFromEntity(response.Vehicle));
                if (response.Type == Service.Prison) { cfx.TaskVehicleTempAction(API.NetworkGetNetworkIdFromEntity(response.Driver), API.NetworkGetNetworkIdFromEntity(response.Vehicle), 1, 1500); }
            }
        }

        internal static bool Cancel(string owner)
        {
            Response response;
            if (owner == null || !Active.TryGetValue(owner, out response)) { return false; }
            Active.Remove(owner);
            if (response.Type == Service.Prison && response.Finished && response.Target.Exists() &&
                API.DoesEntityExist(response.Vehicle) && API.GetVehiclePedIsIn(response.Target.Handle, false) == response.Vehicle &&
                !API.IsPedAPlayer(response.Target.Handle))
            {
                API.DeleteEntity(response.Target.Handle);
            }
            response.Scene.Cleanup();
            return true;
        }

        internal static void Stop()
        {
            foreach (var owner in Active.Keys.ToArray()) { Cancel(owner); }
            LastRequest.Clear();
        }
    }
}
