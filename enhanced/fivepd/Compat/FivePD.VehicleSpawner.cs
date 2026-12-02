using System;
using System.Collections.Generic;
using System.Threading.Tasks;
using CitizenFX.Core;
using CitizenFX.Core.Native;
using FivePD.Common.Models;
using FivePD.Server.EntityWrappers;
using FivePD.Server.EntityWrappers.VehicleWrapper;
using FivePD.Server.Interfaces;
using FivePD.Server.Models;
using FivePD.Server.UIModels;
using Newtonsoft.Json;
using Newtonsoft.Json.Linq;
using Serilog;

namespace FivePD.EnhancedCompat
{
    public static class VehicleSpawner
    {
        public static async Task<FVehicle> SpawnVehicle(uint model, Vector3 position, float heading)
        {
            int handle = API.CreateVehicle(model, position.X, position.Y, position.Z, heading, true, false);
            if (handle == 0)
            {
                throw new InvalidOperationException("FiveM returned no handle for the vehicle.");
            }

            for (int attempt = 0; attempt < 50 && !IsNetworkedVehicleReady(handle); attempt++)
            {
                await Task.Delay(100);
            }
            if (!IsNetworkedVehicleReady(handle))
            {
                if (API.DoesEntityExist(handle))
                {
                    API.DeleteEntity(handle);
                }
                throw new TimeoutException("FiveM did not create a networked vehicle within five seconds.");
            }

            return FVehicle.FromVehicle(new Vehicle(handle));
        }

        private static bool IsNetworkedVehicleReady(int handle)
        {
            return API.DoesEntityExist(handle) && API.NetworkGetNetworkIdFromEntity(handle) > 0;
        }

        public static async Task SpawnFromMenu(
            VehicleSelectorMenu menu, IGameNotificationService notifications, IEntityService entities,
            IEventService events, IVehicleConfigService vehicles, FPlayer player, int index)
        {
            if (player == null || !menu.CanOpen(player))
            {
                return;
            }

            var options = vehicles.GetAll(VehicleConfigType.Police);
            if (index < 0 || index >= options.Count)
            {
                Notify(notifications, player, "No police vehicle is available for that selection.");
                return;
            }

            var selected = options[index];
            var before = player.GetUnderlyingPlayer();
            var ped = before == null ? null : before.Character;
            if (ped == null || !API.DoesEntityExist(ped.Handle))
            {
                return;
            }
            int pedHandle = ped.Handle;
            int previous = API.GetVehiclePedIsIn(pedHandle, false);
            FVehicle spawned;
            try
            {
                spawned = await entities.SpawnVehicleAsync(
                    (uint)API.GetHashKey(selected.Model), ped.Position, ped.Heading, false);
            }
            catch (Exception exception)
            {
                Log.Warning(exception, "FivePD failed to spawn the selected police vehicle ({Model}).", selected.Model);
                Notify(notifications, player, "The selected police vehicle could not be spawned.");
                return;
            }

            var vehicle = spawned == null ? null : spawned.GetUnderlyingVehicle;
            if (vehicle == null)
            {
                Notify(notifications, player, "The selected police vehicle is unavailable.");
                return;
            }

            var current = player.GetUnderlyingPlayer();
            if (current == null || current.Character == null || current.Character.Handle != pedHandle ||
                !API.DoesEntityExist(pedHandle))
            {
                API.DeleteEntity(vehicle.Handle);
                return;
            }

            bool replacePrevious = previous != 0 && previous != vehicle.Handle &&
                API.GetPedInVehicleSeat(previous, -1) == pedHandle;
            API.SetPedIntoVehicle(pedHandle, vehicle.Handle, -1);
            if (replacePrevious)
            {
                API.DeleteEntity(previous);
            }

            events.TriggerEventStrictWithoutCallback(current, "fivepd:vehicle:setCosmetics",
                JsonConvert.SerializeObject(new
                {
                    NetworkId = spawned.NetworkId,
                    Livery = selected.Livery,
                    Extras = selected.Extras ?? new List<int>()
                }));
        }

        private static void Notify(IGameNotificationService notifications, FPlayer player, string message)
        {
            if (player.GetUnderlyingPlayer() != null)
            {
                var options = new JObject { { "Title", "FivePD" }, { "Message", message } };
                notifications.Notify(player, options.ToObject<GameNotificationOptions>());
            }
        }
    }
}
