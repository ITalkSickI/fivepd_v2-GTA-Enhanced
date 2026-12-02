using System;
using System.Collections.Generic;
using System.Linq;
using CitizenFX.Core;
using CitizenFX.Core.Native;
using FivePD.Server.Interfaces;

namespace FivePD.IA.LegacyPatrol
{
    internal static class ClassicFleet
    {
        private sealed class Entry
        {
            internal TrackedEntity Vehicle;
            internal DateTime RequestedAt;
            internal DateTime Cleanup;
        }

        private static readonly Dictionary<int, Entry> Vehicles = new Dictionary<int, Entry>();

        internal static string Spawn(int officerId, Ped officer, string model, IEntityService entities)
        {
            Entry old;
            var now = DateTime.UtcNow;
            if (officerId <= 0 || (Vehicles.Count >= 32 && !Vehicles.ContainsKey(officerId))) { return "The classic fleet is busy."; }
            if (Vehicles.TryGetValue(officerId, out old) && old.Vehicle.Exists())
            {
                if (old.RequestedAt.AddSeconds(12) > now || TrackedEntity.HasPlayerOccupant(old.Vehicle.Handle))
                {
                    return "Leave your previous classic vehicle and wait before requesting another.";
                }
            }
            float heading = officer.Heading;
            double radians = heading * Math.PI / 180d;
            var spawn = officer.Position + new Vector3(-(float)Math.Sin(radians) * 5f, (float)Math.Cos(radians) * 5f, 0.1f);
            int bucket = API.GetEntityRoutingBucket(officer.Handle);
            if (entities.GetVehiclesInRangeOfEntity(officer, 100f).Any(vehicle =>
                API.GetEntityRoutingBucket(vehicle.Handle) == bucket && vehicle.Position.DistanceToSquared(spawn) <= 16f))
            {
                return "The space in front of you is blocked.";
            }
            int handle = API.CreateVehicleServerSetter(unchecked((uint)API.GetHashKey(model)), "automobile", spawn.X, spawn.Y, spawn.Z, heading);
            if (handle == 0 || !API.DoesEntityExist(handle)) { return "FiveM could not create the configured classic vehicle."; }
            int netId = API.NetworkGetNetworkIdFromEntity(handle);
            if (netId <= 0) { API.DeleteEntity(handle); return "The classic vehicle could not be networked."; }
            API.SetEntityRoutingBucket(handle, bucket);
            if (old != null && old.Vehicle.Exists() && !TrackedEntity.HasPlayerOccupant(old.Vehicle.Handle)) { API.DeleteEntity(old.Vehicle.Handle); }
            Vehicles[officerId] = new Entry { Vehicle = new TrackedEntity(handle, netId, true), RequestedAt = now, Cleanup = now.AddMinutes(4) };
            return "Classic vehicle available in front of you.";
        }

        internal static void Tick()
        {
            var now = DateTime.UtcNow;
            foreach (var item in Vehicles.ToArray())
            {
                var entry = item.Value;
                if (!entry.Vehicle.Exists()) { Vehicles.Remove(item.Key); continue; }
                if (entry.Cleanup <= now && !TrackedEntity.HasPlayerOccupant(entry.Vehicle.Handle))
                {
                    API.DeleteEntity(entry.Vehicle.Handle);
                    Vehicles.Remove(item.Key);
                }
            }
        }

        internal static void Stop()
        {
            foreach (var entry in Vehicles.Values)
            {
                if (entry.Vehicle.Exists() && !TrackedEntity.HasPlayerOccupant(entry.Vehicle.Handle)) { API.DeleteEntity(entry.Vehicle.Handle); }
            }
            Vehicles.Clear();
        }
    }
}
