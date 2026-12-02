using System;
using System.Threading.Tasks;
using CitizenFX.Core;
using Cfx = CitizenFX.Core.Native.API;

namespace FivePD.EnhancedCompat
{
    public static partial class ClientCompatibility
    {
        public static async Task SeatNetworkPedAsync(Ped ped, int vehicleNetworkId, VehicleSeat seat)
        {
            if (ped == null || vehicleNetworkId <= 0 || (int)seat < -1) { return; }
            try
            {
                int pedHandle = ped.Handle;
                if (pedHandle == 0 || !Cfx.DoesEntityExist(pedHandle)) { return; }
                int pedNetworkId = Cfx.NetworkGetNetworkIdFromEntity(pedHandle);
                if (pedNetworkId <= 0) { return; }

                for (int attempt = 0; attempt < 30; attempt++)
                {
                    if (!Cfx.DoesEntityExist(pedHandle) || Cfx.GetEntityType(pedHandle) != 1 ||
                        Cfx.NetworkGetNetworkIdFromEntity(pedHandle) != pedNetworkId) { return; }

                    if (Cfx.NetworkDoesEntityExistWithNetworkId(vehicleNetworkId))
                    {
                        int vehicle = Cfx.NetworkGetEntityFromNetworkId(vehicleNetworkId);
                        if (vehicle != 0 && Cfx.DoesEntityExist(vehicle))
                        {
                            if (Cfx.GetEntityType(vehicle) != 2 || (int)seat >= Cfx.GetVehicleModelNumberOfSeats((uint)Cfx.GetEntityModel(vehicle)) - 1)
                            {
                                return;
                            }
                            int occupant = Cfx.GetPedInVehicleSeat(vehicle, (int)seat);
                            if (occupant != 0) { return; }
                            if (Cfx.NetworkHasControlOfEntity(pedHandle))
                            {
                                Cfx.SetPedIntoVehicle(pedHandle, vehicle, (int)seat);
                                return;
                            }
                        }
                    }
                    await BaseScript.Delay(35);
                }
                Debug.WriteLine("[FivePD] NPC seating skipped: vehicle or NPC control did not become available.");
            }
            catch (Exception exception)
            {
                // This runs from the original async-void event. Never let a transient
                // game-native failure escape the handler and crash the game client.
                Debug.WriteLine("[FivePD] NPC seating skipped: " + exception.Message);
            }
        }
    }
}
