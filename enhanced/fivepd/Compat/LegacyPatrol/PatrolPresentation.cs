using System;
using System.Collections.Generic;
using System.Linq;
using CitizenFX.Core;
using CitizenFX.Core.Native;
using Newtonsoft.Json;

namespace FivePD.IA.LegacyPatrol
{
    // Authoritative client instructions are delivered by the server, not trusted from writable entity state bags.
    internal static class PatrolPresentation
    {
        private sealed class EntityView
        {
            internal TrackedEntity Entity;
            internal int Bucket;
            internal bool WasDown;
            public int Id { get; set; }
            public int Model { get; set; }
            public string Role { get; set; }
            public int Reference { get; set; }
            public bool Spike { get; set; }
            public int? Livery { get; set; }
            public int[] Extras { get; set; }
            public bool? Locked { get; set; }
            public float[] Destination { get; set; }
        }

        private static readonly Dictionary<int, EntityView> Entries = new Dictionary<int, EntityView>();
        private static readonly Dictionary<string, int> LastBucket = new Dictionary<string, int>();
        private static bool _changed;
        private static DateTime _nextRefresh;

        private static EntityView Entry(int handle, bool vehicle)
        {
            int id = API.NetworkGetNetworkIdFromEntity(handle);
            if (id <= 0) { throw new InvalidOperationException("Legacy patrol entity is not networked."); }
            EntityView view;
            int model = API.GetEntityModel(handle);
            if (!Entries.TryGetValue(id, out view) || view.Entity.Handle != handle || view.Model != model)
            {
                view = new EntityView { Entity = new TrackedEntity(handle, id, vehicle), Id = id, Model = model };
                Entries[id] = view;
            }
            view.Bucket = API.GetEntityRoutingBucket(handle);
            _changed = true;
            return view;
        }

        internal static void Actor(int handle, string role, int reference)
        {
            var view = Entry(handle, false);
            view.Role = role; view.Reference = reference;
        }

        internal static void Spike(int handle) { Entry(handle, false).Spike = true; }
        internal static void TrackVehicle(int handle) { Entry(handle, true); }

        internal static void Garage(int handle, int livery, int[] extras)
        {
            var view = Entry(handle, true);
            view.Livery = livery; view.Extras = extras; view.Locked = true;
        }

        internal static void Unlock(int handle) { Entry(handle, true).Locked = false; }

        internal static void ResponseDestination(int handle, Vector3 target, bool air)
        {
            var view = Entry(handle, true);
            view.Destination = new[] { target.X, target.Y, target.Z };
            if (air) { view.Livery = 1; }
        }

        internal static void Remove(TrackedEntity entity)
        {
            EntityView current;
            if (Entries.TryGetValue(entity.NetId, out current) && current.Entity.Handle == entity.Handle)
            {
                Entries.Remove(entity.NetId);
                _changed = true;
            }
        }

        internal static void OnDropped(string handle) { if (handle != null) { LastBucket.Remove(handle); } }

        internal static void Flush()
        {
            var players = TrackedEntity.Players;
            if (players == null) { return; }
            foreach (var view in Entries.Values.ToArray())
            {
                if (!view.Entity.Exists() || API.GetEntityModel(view.Entity.Handle) != view.Model) { Remove(view.Entity); continue; }
                int bucket = API.GetEntityRoutingBucket(view.Entity.Handle);
                if (bucket != view.Bucket) { view.Bucket = bucket; _changed = true; }
                if (view.Role == "unconscious")
                {
                    if (API.GetEntityHealth(view.Entity.Handle) <= 0) { view.WasDown = true; }
                    else if (view.WasDown) { view.Role = "witness"; _changed = true; }
                }
            }
            var now = DateTime.UtcNow;
            bool refresh = _changed || _nextRefresh <= now;
            _changed = false;
            if (refresh) { _nextRefresh = now.AddSeconds(15); }
            var snapshots = new Dictionary<int, string>();
            foreach (var player in players)
            {
                var ped = player.Character;
                if (ped == null || ped.Handle == 0 || !API.DoesEntityExist(ped.Handle)) { continue; }
                int bucket = API.GetEntityRoutingBucket(ped.Handle);
                int previous;
                if (!refresh && LastBucket.TryGetValue(player.Handle, out previous) && previous == bucket) { continue; }
                string payload;
                if (!snapshots.TryGetValue(bucket, out payload))
                {
                    payload = JsonConvert.SerializeObject(Entries.Values.Where(view => view.Bucket == bucket).ToArray());
                    snapshots.Add(bucket, payload);
                }
                LastBucket[player.Handle] = bucket;
                player.TriggerEvent("fivepd:legacy:presentation", payload);
            }
        }

        internal static void Reset()
        {
            Entries.Clear(); LastBucket.Clear(); _changed = true;
            Flush();
        }
    }
}
