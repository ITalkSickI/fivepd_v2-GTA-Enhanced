using System;
using System.Collections.Generic;
using System.Linq;
using CitizenFX.Core;
using CitizenFX.Core.Native;

namespace FivePD.IA.LegacyPatrol
{
    public sealed class PatrolScene
    {
        private readonly List<TrackedEntity> _spawned = new List<TrackedEntity>();
        private readonly int _bucket;
        internal readonly DateTime Expires = DateTime.UtcNow.AddMinutes(25);

        internal PatrolScene(int bucket) { _bucket = bucket; }

        internal int Ped(string model, Vector3 position, float heading, string role, int targetNetId)
        {
            int handle = API.CreatePed(26, unchecked((uint)API.GetHashKey(model)),
                position.X, position.Y, position.Z, heading, true, true);
            Track(handle, false);
            PatrolPresentation.Actor(handle, role, targetNetId);
            return handle;
        }

        internal int Vehicle(string model, string kind, Vector3 position, float heading)
        {
            int handle = API.CreateVehicleServerSetter(unchecked((uint)API.GetHashKey(model)), kind,
                position.X, position.Y, position.Z, heading);
            Track(handle, true);
            PatrolPresentation.TrackVehicle(handle);
            return handle;
        }

        private void Track(int handle, bool vehicle)
        {
            if (handle == 0 || !API.DoesEntityExist(handle))
            {
                throw new InvalidOperationException("FiveM did not create an entity for the scene.");
            }
            int networkId = API.NetworkGetNetworkIdFromEntity(handle);
            if (networkId <= 0)
            {
                API.DeleteEntity(handle);
                throw new InvalidOperationException("A scene entity is missing its network ID.");
            }
            _spawned.Add(new TrackedEntity(handle, networkId, vehicle));
            API.SetEntityRoutingBucket(handle, _bucket);
        }

        internal void Cleanup()
        {
            // NPCs first; never remove a vehicle with a player still inside it.
            foreach (var entity in _spawned.OrderBy(item => item.Vehicle))
            {
                PatrolPresentation.Remove(entity);
                if (entity.Exists() && (!entity.Vehicle || !TrackedEntity.HasPlayerOccupant(entity.Handle)))
                {
                    API.DeleteEntity(entity.Handle);
                }
            }
            _spawned.Clear();
        }
    }

    internal sealed class TrackedEntity
    {
        internal static PlayerList Players;
        internal readonly int Handle;
        internal readonly int NetId;
        internal readonly bool Vehicle;

        internal TrackedEntity(int handle, int netId, bool vehicle)
        {
            Handle = handle; NetId = netId; Vehicle = vehicle;
        }

        internal bool Exists()
        {
            return API.DoesEntityExist(Handle) && API.NetworkGetNetworkIdFromEntity(Handle) == NetId &&
                API.NetworkGetEntityFromNetworkId(NetId) == Handle;
        }

        internal static bool HasPlayerOccupant(int vehicle)
        {
            // Use each player ped, not a model-specific seat count (buses have more than eight seats).
            if (Players == null) { return true; }
            foreach (var player in Players)
            {
                var ped = player.Character;
                if (ped != null && ped.Handle != 0 && API.GetVehiclePedIsIn(ped.Handle, false) == vehicle)
                {
                    return true;
                }
            }
            return false;
        }
    }

    internal static class PatrolScenes
    {
        private static readonly Dictionary<Guid, PatrolScene> Scenes = new Dictionary<Guid, PatrolScene>();

        internal static PatrolScene Begin(Guid id, int bucket)
        {
            if (id == Guid.Empty || Scenes.Count >= 30 || Scenes.ContainsKey(id)) { return null; }
            var scene = new PatrolScene(bucket);
            Scenes.Add(id, scene);
            return scene;
        }

        internal static void Release(Guid id)
        {
            PatrolScene scene;
            if (!Scenes.TryGetValue(id, out scene)) { return; }
            Scenes.Remove(id);
            scene.Cleanup();
        }

        internal static void Sweep(bool all)
        {
            var now = DateTime.UtcNow;
            foreach (var id in Scenes.Where(scene => all || scene.Value.Expires <= now).Select(scene => scene.Key).ToArray())
            {
                Release(id);
            }
        }
    }
}
