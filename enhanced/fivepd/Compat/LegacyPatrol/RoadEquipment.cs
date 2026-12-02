using System;
using System.Collections.Generic;
using System.Linq;
using CitizenFX.Core;
using CitizenFX.Core.Native;
using FivePD.Server.Interfaces;

namespace FivePD.IA.LegacyPatrol
{
    internal static class RoadEquipment
    {
        private sealed class Strip
        {
            internal TrackedEntity Object;
            internal DateTime Until;
        }

        private static readonly Dictionary<string, Strip> Placed = new Dictionary<string, Strip>();

        internal static string Toggle(string owner, Ped officer, IEntityService entities, IEnumerable<int> models)
        {
            Strip placed;
            int bucket = API.GetEntityRoutingBucket(officer.Handle);
            if (Placed.TryGetValue(owner, out placed))
            {
                if (!placed.Object.Exists()) { Placed.Remove(owner); }
                else if (bucket == API.GetEntityRoutingBucket(placed.Object.Handle) &&
                    officer.Position.DistanceToSquared(API.GetEntityCoords(placed.Object.Handle)) <= 36f)
                {
                    Remove(owner);
                    return "Spike strip removed.";
                }
                else { return "Return to your existing spike strip to remove it."; }
            }
            if (Placed.Count >= 24 || API.GetVehiclePedIsIn(officer.Handle, false) != 0)
            {
                return "A spike strip cannot be placed here.";
            }

            var allowed = new HashSet<int>(models);
            var patrol = entities.GetVehiclesInRangeOfEntity(officer, 49f).FirstOrDefault(vehicle =>
                API.GetEntityRoutingBucket(vehicle.Handle) == bucket && allowed.Contains(API.GetEntityModel(vehicle.Handle)));
            if (patrol == null) { return "Stand by a configured police vehicle to deploy a spike strip."; }

            var p = officer.Position;
            int handle = API.CreateObjectNoOffset(unchecked((uint)API.GetHashKey("p_ld_stinger_s")),
                p.X, p.Y, p.Z - 0.94f, true, true, false);
            if (handle == 0 || !API.DoesEntityExist(handle)) { return "FiveM could not create the spike strip."; }
            int netId = API.NetworkGetNetworkIdFromEntity(handle);
            if (netId <= 0) { API.DeleteEntity(handle); return "The spike strip could not be networked."; }
            API.SetEntityRoutingBucket(handle, bucket);
            API.SetEntityHeading(handle, officer.Heading);
            API.FreezeEntityPosition(handle, true);
            PatrolPresentation.Spike(handle);
            Placed.Add(owner, new Strip { Object = new TrackedEntity(handle, netId, false), Until = DateTime.UtcNow.AddMinutes(10) });
            return "Spike strip placed for up to ten minutes.";
        }

        internal static void Remove(string owner)
        {
            Strip strip;
            if (owner == null || !Placed.TryGetValue(owner, out strip)) { return; }
            Placed.Remove(owner);
            PatrolPresentation.Remove(strip.Object);
            if (strip.Object.Exists()) { API.DeleteEntity(strip.Object.Handle); }
        }

        internal static void Tick()
        {
            var now = DateTime.UtcNow;
            foreach (var owner in Placed.Where(entry => entry.Value.Until <= now || !entry.Value.Object.Exists())
                .Select(entry => entry.Key).ToArray()) { Remove(owner); }
        }

        internal static void Stop()
        {
            foreach (var owner in Placed.Keys.ToArray()) { Remove(owner); }
        }
    }
}
