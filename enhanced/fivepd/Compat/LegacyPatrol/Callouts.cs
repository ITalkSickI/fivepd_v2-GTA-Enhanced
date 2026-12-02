using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading.Tasks;
using CitizenFX.Core;
using CitizenFX.Core.Native;
using FivePD.Common.Enums;
using FivePD.Server.API;
using FivePD.Server.EntityWrappers;
using FivePD.Server.Interfaces.Addons;
using FivePD.Server.Models;
using Newtonsoft.Json.Linq;

namespace FivePD.IA.LegacyPatrol
{
    public abstract class PatrolCallout : Callout
    {
        private readonly IAddonLoggerService _logger;

        protected PatrolCallout(IAddonLoggerService logger) { _logger = logger; }

        protected abstract CalloutSetupProperties Describe();
        protected abstract void Stage(PatrolScene scene, Vector3 location, int officerNetId);

        public override Task<CalloutSetupProperties> Setup() { return Task.FromResult(Describe()); }
        public override Task<bool> CanBeDispatched() { return Task.FromResult(true); }
        public override Task OnDispatched(List<Unit> units) { return Task.CompletedTask; }
        public override Task OnUnitAssigned(Unit unit) { return Task.CompletedTask; }
        public override Task OnUnitUnassigned(Unit unit) { return Task.CompletedTask; }
        public override Task OnAccepted(Unit unit) { return Task.CompletedTask; }
        public override Task OnCompleted()
        {
            PatrolScenes.Release(Id);
            return Task.CompletedTask;
        }

        public override Task OnPlayerEnteredInActivityZone(FPlayer player)
        {
            if (player == null || !player.IsOnDuty || !Units.Any(unit => unit.Players.Any(member => member.NetId == player.NetId)))
            {
                return Task.CompletedTask;
            }
            var source = player.GetUnderlyingPlayer();
            var ped = source == null ? null : source.Character;
            float range = ActivityRadius + 10f;
            if (ped == null || ped.Handle == 0 || !API.DoesEntityExist(ped.Handle) ||
                ped.Position.DistanceToSquared(Location) > range * range)
            {
                return Task.CompletedTask;
            }

            var scene = PatrolScenes.Begin(Id, API.GetEntityRoutingBucket(ped.Handle));
            if (scene == null) { return Task.CompletedTask; }
            try
            {
                Stage(scene, Location, ped.NetworkId);
            }
            catch (Exception exception)
            {
                PatrolScenes.Release(Id);
                _logger.Information("Could not stage legacy callout " + GetType().Name + ": " + exception.Message);
            }
            return Task.CompletedTask;
        }

        protected static CalloutSetupProperties DescriptionOf(string title, string briefing, FPriority priority, params Vector3[] positions)
        {
            var locations = new JArray();
            foreach (var point in positions)
            {
                locations.Add(new JObject { { "X", point.X }, { "Y", point.Y }, { "Z", point.Z } });
            }
            // The upstream model has init-only setters, which the legacy SDK's compiler cannot reference.
            return new JObject
            {
                { "Title", title }, { "Description", briefing }, { "Priority", (int)priority },
                { "ActivityRadius", 45f }, { "Locations", locations }
            }.ToObject<CalloutSetupProperties>();
        }

        protected static Vector3 Point(float x, float y, float z)
        {
            // Field initialization also works in headless tests using the Cfx reference assembly.
            return new Vector3 { X = x, Y = y, Z = z };
        }
    }

    public sealed class ActiveShooters : PatrolCallout
    {
        public ActiveShooters(IAddonLoggerService logger) : base(logger) { }
        protected override CalloutSetupProperties Describe()
        {
            return DescriptionOf("Active shooters", "Reports of two armed suspects. Respond to the marked scene and secure it.",
                FPriority.Code3, Point(723.24f, -148.43f, 50.49f), Point(-2613.40f, 1871.93f, 167.32f));
        }
        protected override void Stage(PatrolScene scene, Vector3 p, int officer)
        {
            scene.Ped("g_m_y_lost_01", p, 180f, "armed", officer);
            scene.Ped("g_m_y_lost_02", p + new Vector3(3f, 2f, 0f), 180f, "armed", officer);
            scene.Ped("a_m_y_business_01", p + new Vector3(5f, -2f, 0f), 0f, "cower", 0);
        }
    }

    public sealed class Mugging : PatrolCallout
    {
        public Mugging(IAddonLoggerService logger) : base(logger) { }
        protected override CalloutSetupProperties Describe()
        {
            return DescriptionOf("Mugging", "A victim is being threatened. The suspect may run when officers arrive.",
                FPriority.Code2, Point(308.80f, -203.65f, 54.09f), Point(-1258.12f, -775.44f, 17.73f));
        }
        protected override void Stage(PatrolScene scene, Vector3 p, int officer)
        {
            scene.Ped("a_f_y_tourist_01", p, 145f, "cower", 0);
            scene.Ped("g_m_y_ballaorig_01", p + new Vector3(2f, 0f, 0f), 80f, "flee", officer);
        }
    }

    public sealed class SlowVehicle : PatrolCallout
    {
        public SlowVehicle(IAddonLoggerService logger) : base(logger) { }
        protected override CalloutSetupProperties Describe()
        {
            return DescriptionOf("Slow vehicle", "Check a vehicle obstructing the road by travelling unusually slowly.",
                FPriority.Code1, Point(1724.98f, 4704.23f, 43.1f), Point(861.91f, -1354.45f, 26.1f));
        }
        protected override void Stage(PatrolScene scene, Vector3 p, int officer)
        {
            int vehicle = scene.Vehicle("asea", "automobile", p, 185f);
            scene.Ped("a_m_m_business_01", p + new Vector3(2f, 0f, 0f), 185f, "slowdriver", API.NetworkGetNetworkIdFromEntity(vehicle));
        }
    }

    public sealed class UnconsciousPerson : PatrolCallout
    {
        public UnconsciousPerson(IAddonLoggerService logger) : base(logger) { }
        protected override CalloutSetupProperties Describe()
        {
            return DescriptionOf("Unconscious person", "Check on an unresponsive person. Request medical assistance if needed.",
                FPriority.Code2, Point(301.14f, -1439.73f, 29.97f), Point(1755.16f, 3298.93f, 41.15f));
        }
        protected override void Stage(PatrolScene scene, Vector3 p, int officer)
        {
            scene.Ped("a_m_y_hipster_01", p, 0f, "unconscious", 0);
            scene.Ped("a_f_y_genhot_01", p + new Vector3(2f, 1f, 0f), 175f, "witness", 0);
        }
    }

    public sealed class ParkingViolation : PatrolCallout
    {
        public ParkingViolation(IAddonLoggerService logger) : base(logger) { }
        protected override CalloutSetupProperties Describe()
        {
            return DescriptionOf("Parking violation", "Locate the parked vehicle, document the violation and request a tow if appropriate.",
                FPriority.Code1, Point(226.51f, -818.14f, 30.12f), Point(-1183.21f, -1503.34f, 4.38f));
        }
        protected override void Stage(PatrolScene scene, Vector3 p, int officer)
        {
            scene.Vehicle("primo", "automobile", p, 34f);
        }
    }

    public sealed class DomesticDispute : PatrolCallout
    {
        public DomesticDispute(IAddonLoggerService logger) : base(logger) { }
        protected override CalloutSetupProperties Describe()
        {
            return DescriptionOf("Domestic dispute", "Neighbours report a heated argument. Find the two people and de-escalate the situation.",
                FPriority.Code2, Point(85.87f, -1958.50f, 21.12f), Point(1975.80f, 3819.96f, 33.44f));
        }
        protected override void Stage(PatrolScene scene, Vector3 p, int officer)
        {
            scene.Ped("a_m_y_genstreet_01", p, 270f, "argue", 0);
            scene.Ped("a_f_y_hipster_02", p + new Vector3(1.7f, 0f, 0f), 90f, "argue", 0);
        }
    }

    public sealed class Trespassing : PatrolCallout
    {
        public Trespassing(IAddonLoggerService logger) : base(logger) { }
        protected override CalloutSetupProperties Describe()
        {
            return DescriptionOf("Trespassing", "A person has entered a restricted area. Locate and question them.", FPriority.Code2,
                Point(-935f, 196f, 67f), Point(-936f, 202f, 67f));
        }
        protected override void Stage(PatrolScene scene, Vector3 p, int officer)
        {
            scene.Ped("a_m_m_skater_01", p, 20f, "loiter", 0);
        }
    }
}
