using System;
using System.Threading.Tasks;
using CitizenFX.Core;
using FivePD.EnhancedCompat;
using Api = CitizenFX.Core.Native.API;

namespace CitizenFX.Core
{
    public sealed class Ped { public int Handle { get { return 11; } } }
    public enum VehicleSeat { Driver = -1 }
    public static class Debug { public static void WriteLine(string message) { } }
    public static class BaseScript
    {
        public static Task Delay(int duration) { Api.Ticks++; return Task.FromResult(0); }
    }
}

namespace CitizenFX.Core.Native
{
    public static class API
    {
        public static int Ticks, ReadyAt, PedGoneAt, PedReusedAt, ControlAt, Occupant, TargetType, Placed;
        public static bool Failed;
        public static bool DoesEntityExist(int handle) { return handle == 22 || (handle == 11 && Ticks < PedGoneAt); }
        public static int GetEntityType(int handle) { return handle == 11 ? 1 : TargetType; }
        public static int NetworkGetNetworkIdFromEntity(int handle) { return Ticks < PedReusedAt ? 111 : 112; }
        public static bool NetworkDoesEntityExistWithNetworkId(int id) { return id == 222 && Ticks >= ReadyAt; }
        public static int NetworkGetEntityFromNetworkId(int id) { return 22; }
        public static int GetEntityModel(int handle) { return 234; }
        public static int GetVehicleModelNumberOfSeats(uint model) { return 4; }
        public static int GetPedInVehicleSeat(int vehicle, int seat) { return Occupant; }
        public static bool NetworkHasControlOfEntity(int handle) { return Ticks >= ControlAt; }
        public static void SetPedIntoVehicle(int ped, int vehicle, int seat)
        {
            if (Failed) { throw new InvalidOperationException("simulated native failure"); }
            if (ped == 11 && vehicle == 22 && seat == -1) { Placed++; }
        }
    }
}

internal static class NpcSeatingFixture
{
    private static void Reset()
    {
        Api.Ticks = Api.ReadyAt = Api.ControlAt = Api.Occupant = Api.Placed = 0;
        Api.PedGoneAt = Api.PedReusedAt = int.MaxValue;
        Api.TargetType = 2;
        Api.Failed = false;
    }

    private static void Check(string test, int placed, Action config, int ticks = 0, int seat = -1, int vehicle = 222)
    {
        Reset();
        config();
        ClientCompatibility.SeatNetworkPedAsync(new Ped(), vehicle, (VehicleSeat)seat).GetAwaiter().GetResult();
        if (Api.Placed != placed || Api.Ticks != ticks) { throw new Exception("Failed NPC seating case: " + test); }
    }

    public static void Main()
    {
        Check("already loaded", 1, () => { });
        Check("loads and gains control later", 1, () => { Api.ReadyAt = 3; Api.ControlAt = 5; }, 5);
        Check("never loads", 0, () => { Api.ReadyAt = 999; }, 30);
        Check("never gains control", 0, () => { Api.ControlAt = 999; }, 30);
        Check("NPC despawns", 0, () => { Api.ReadyAt = 5; Api.PedGoneAt = 2; }, 2);
        Check("NPC handle points to a different net ID", 0, () => { Api.ReadyAt = 5; Api.PedReusedAt = 2; }, 2);
        Check("not a vehicle", 0, () => { Api.TargetType = 1; });
        Check("occupied", 0, () => { Api.Occupant = 101; });
        Check("invalid ID", 0, () => { }, vehicle: 0);
        Check("invalid seat", 0, () => { }, seat: 3);
        Check("native call throws", 0, () => { Api.Failed = true; });
        ClientCompatibility.SeatNetworkPedAsync(null, 222, VehicleSeat.Driver).GetAwaiter().GetResult();
        Console.WriteLine("NPC seating passed: delayed streaming/ownership, invalid target, wrong entity type, occupied/invalid seat, despawn, and native failure.");
    }
}
