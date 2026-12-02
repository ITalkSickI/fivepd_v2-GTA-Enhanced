using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using CitizenFX.Core;
using CitizenFX.Core.Native;

namespace FivePD.IA.LegacyPatrol
{
    internal static class Garages
    {
        private sealed class Bay
        {
            internal GarageSlot Slot;
            internal TrackedEntity Parked;
            internal DateTime NextSpawn;
            internal readonly List<Borrowed> Out = new List<Borrowed>();
        }

        private sealed class Borrowed
        {
            internal TrackedEntity Vehicle;
            internal DateTime RemoveAfter;
        }

        private static readonly List<Bay> Bays = new List<Bay>();

        internal static void Start(PatrolLayout layout)
        {
            Bays.Clear();
            foreach (var slot in layout.Garages) { Bays.Add(new Bay { Slot = slot }); }
        }

        internal static void Tick()
        {
            if (TrackedEntity.Players == null || Bays.Count == 0) { return; }
            var now = DateTime.UtcNow;
            foreach (var bay in Bays)
            {
                for (int i = bay.Out.Count - 1; i >= 0; i--)
                {
                    Borrowed borrowed = bay.Out[i];
                    if (!borrowed.Vehicle.Exists()) { bay.Out.RemoveAt(i); continue; }
                    if (borrowed.RemoveAfter <= now && !TrackedEntity.HasPlayerOccupant(borrowed.Vehicle.Handle) &&
                        !PlayerNearby(API.GetEntityCoords(borrowed.Vehicle.Handle), 80f * 80f))
                    {
                        API.DeleteEntity(borrowed.Vehicle.Handle);
                        bay.Out.RemoveAt(i);
                    }
                }

                if (bay.Parked != null && !bay.Parked.Exists()) { bay.Parked = null; }
                if (bay.Parked != null && API.GetEntityCoords(bay.Parked.Handle).DistanceToSquared(bay.Slot.Coords) > 100f)
                {
                    MarkOut(bay, now);
                }
                if (bay.Parked != null || bay.Out.Count >= 3 || bay.NextSpawn > now ||
                    !PlayerNearby(bay.Slot.Coords, 160f * 160f) || PadBlocked(bay.Slot.Coords)) { continue; }

                bay.NextSpawn = now.AddSeconds(15);
                GarageSlot slot = bay.Slot;
                int handle = API.CreateVehicleServerSetter(unchecked((uint)API.GetHashKey(slot.Model)), slot.Type,
                    slot.X, slot.Y, slot.Z, slot.Heading);
                if (handle == 0 || !API.DoesEntityExist(handle)) { continue; }
                int netId = API.NetworkGetNetworkIdFromEntity(handle);
                if (netId <= 0) { API.DeleteEntity(handle); continue; }
                bay.Parked = new TrackedEntity(handle, netId, true);
                PatrolPresentation.Garage(handle, slot.Livery, (slot.Extras ?? new List<int>())
                    .Where(extra => extra >= 0 && extra <= 20).Distinct().ToArray());
                API.SetVehicleDoorsLocked(handle, 2);
            }
        }

        internal static bool Collect(Ped officer)
        {
            if (officer == null || API.GetEntityRoutingBucket(officer.Handle) != 0 ||
                API.GetVehiclePedIsIn(officer.Handle, false) != 0) { return false; }
            foreach (var bay in Bays)
            {
                if (bay.Parked == null || !bay.Parked.Exists() ||
                    officer.Position.DistanceToSquared(API.GetEntityCoords(bay.Parked.Handle)) > 225f ||
                    TrackedEntity.HasPlayerOccupant(bay.Parked.Handle) || API.GetPedInVehicleSeat(bay.Parked.Handle, -1) != 0) { continue; }

                int handle = bay.Parked.Handle;
                PatrolPresentation.Unlock(handle);
                API.SetVehicleDoorsLocked(handle, 1);
                API.SetPedIntoVehicle(officer.Handle, handle, -1);
                MarkOut(bay, DateTime.UtcNow);
                return true;
            }
            return false;
        }

        internal static void Stop()
        {
            foreach (var bay in Bays)
            {
                if (bay.Parked != null) { Clear(bay.Parked); }
                foreach (var entry in bay.Out) { Clear(entry.Vehicle); }
            }
            Bays.Clear();
        }

        private static void Clear(TrackedEntity entry)
        {
            PatrolPresentation.Remove(entry);
            if (entry.Exists() && !TrackedEntity.HasPlayerOccupant(entry.Handle)) { API.DeleteEntity(entry.Handle); }
        }

        private static void MarkOut(Bay bay, DateTime now)
        {
            if (bay.Parked.Exists()) { PatrolPresentation.Unlock(bay.Parked.Handle); }
            bay.Out.Add(new Borrowed { Vehicle = bay.Parked, RemoveAfter = now.AddMinutes(6) });
            bay.Parked = null;
            bay.NextSpawn = now.AddSeconds(30);
        }

        private static bool PlayerNearby(Vector3 position, float square)
        {
            return TrackedEntity.Players.Any(player =>
            {
                var ped = player.Character;
                return ped != null && ped.Handle != 0 && API.GetEntityRoutingBucket(ped.Handle) == 0 &&
                    ped.Position.DistanceToSquared(position) <= square;
            });
        }

        private static bool PadBlocked(Vector3 position)
        {
            // The CitizenFX signature is dynamic. Assign to object before casting so
            // the compiler does not generate a binder call blocked by Enhanced.
            object result = API.GetAllVehicles();
            var vehicles = result as System.Collections.IEnumerable;
            if (vehicles == null) { return true; }
            foreach (object value in vehicles)
            {
                int handle = Convert.ToInt32(value, CultureInfo.InvariantCulture);
                if (handle != 0 && API.DoesEntityExist(handle) && API.GetEntityRoutingBucket(handle) == 0 &&
                    API.GetEntityCoords(handle).DistanceToSquared(position) <= 16f)
                {
                    return true;
                }
            }
            return false;
        }
    }
}
