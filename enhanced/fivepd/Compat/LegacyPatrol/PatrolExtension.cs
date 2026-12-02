using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Threading.Tasks;
using CitizenFX.Core;
using CitizenFX.Core.Native;
using FivePD.Common.Models;
using FivePD.Common.Enums;
using FivePD.Common.ConfigModels.GeneralConfigs;
using FivePD.Server.API;
using FivePD.Server.Database;
using FivePD.Server.EntityWrappers;
using FivePD.Server.EntityWrappers.PedWrapper;
using FivePD.Server.Interfaces;
using FivePD.Server.Interfaces.Addons;
using FivePD.Server.Models;
using FivePD.Server.UIModels.MenuModels;
using Newtonsoft.Json.Linq;

namespace FivePD.IA.LegacyPatrol
{
    public sealed class PatrolExtension : IExtension
    {
        private readonly ITickQueueService _ticks;
        private readonly IMenuService _menus;
        private readonly IControlService _controls;
        private readonly PlayerList _players;
        private readonly EventHandlerDictionary _handlers;
        private readonly IAddonLoggerService _logger;
        private readonly ICfxService _cfx;
        private readonly ClassicMdt _classic;
        private Guid _interval;
        private readonly Dictionary<string, DateTime> _lastTickError = new Dictionary<string, DateTime>();

        public PatrolExtension(ITickQueueService ticks, IMenuService menus, IControlService controls, PlayerList players,
            EventHandlerDictionary handlers, IAddonLoggerService logger, ICfxService cfx,
            IDatabaseConnectionFactory database, IAssistanceServiceManagerService assistance, IEntityService entities)
        {
            _ticks = ticks; _menus = menus; _controls = controls; _players = players;
            _handlers = handlers; _logger = logger; _cfx = cfx;
            _classic = new ClassicMdt(database, assistance, entities, logger);
        }

        public Task OnStartedAsync()
        {
            TrackedEntity.Players = _players;
            Garages.Start(PatrolLayout.Load());
            _menus.Register<LegacyPatrolMenu>();
            _controls.RegisterKeybind("fivepd::legacy::jail-route", "O", "FivePD: Route to jail", LegacyPatrolMenu.RouteFromKey);
            _controls.RegisterKeybind("fivepd::legacy::jail-dropoff", "U", "FivePD: Hand over detainee", LegacyPatrolMenu.JailFromKey);
            _controls.RegisterKeybind("fivepd::legacy::id-card", "J", "FivePD: View nearby NPC's driving licence", LegacyPatrolMenu.IdFromKey);
            _handlers["fivepd:legacy:commitPark"] += new Action<Player, float, float, float, float>(Park);
            _handlers["fivepd:classic:request"] += new Action<Player, int, string, string>(_classic.Handle);
            _handlers["playerDropped"] += new Action<Player, string, string, uint>(OnDropped);
            _interval = _ticks.EnqueueInterval(new Action(Tick), 2500);
            return Task.CompletedTask;
        }

        public Task OnStoppedAsync()
        {
            if (_interval != Guid.Empty) { _ticks.DequeueInterval(_interval); }
            _handlers["fivepd:legacy:commitPark"] -= new Action<Player, float, float, float, float>(Park);
            _handlers["fivepd:classic:request"] -= new Action<Player, int, string, string>(_classic.Handle);
            _handlers["playerDropped"] -= new Action<Player, string, string, uint>(OnDropped);
            PatrolScenes.Sweep(true);
            Garages.Stop();
            ClassicFleet.Stop();
            RoadEquipment.Stop();
            LegacyResponses.Stop();
            _classic.Stop();
            PatrolPresentation.Reset();
            LegacyPatrolMenu.Reset();
            return Task.CompletedTask;
        }

        private void Tick()
        {
            TickPart("scenes", () => PatrolScenes.Sweep(false));
            TickPart("garages", Garages.Tick);
            TickPart("classic fleet", ClassicFleet.Tick);
            TickPart("equipment", RoadEquipment.Tick);
            TickPart("assistance", () => LegacyResponses.Tick(_cfx));
            TickPart("updates", PatrolPresentation.Flush);
        }

        private void TickPart(string name, Action run)
        {
            try { run(); }
            catch (Exception exception)
            {
                DateTime last;
                var now = DateTime.UtcNow;
                if (!_lastTickError.TryGetValue(name, out last) || last.AddSeconds(30) <= now)
                {
                    _lastTickError[name] = now;
                    _logger.Information("Legacy patrol " + name + " failed: " + exception.Message);
                }
            }
        }

        private void OnDropped([FromSource] Player player, string reason, string resource, uint code)
        {
            if (player == null) { return; }
            RoadEquipment.Remove(player.Handle);
            LegacyResponses.Cancel(player.Handle);
            _classic.Drop(player.Handle);
            PatrolPresentation.OnDropped(player.Handle);
        }

        private void Park([FromSource] Player source, float x, float y, float z, float heading)
        {
            var player = source == null ? null : FPlayer.FromPlayer(source);
            var officer = LegacyPatrolMenu.Officer(player);
            if (officer == null || player.Unit.TrafficStop == null) { return; }

            var point = new PatrolPoint { X = x, Y = y, Z = z, Heading = heading };
            var stop = player.Unit.TrafficStop;
            var vehicle = stop.Vehicle.GetUnderlyingVehicle;
            if (!point.IsValid || vehicle == null || !API.DoesEntityExist(vehicle.Handle) ||
                API.GetEntityRoutingBucket(vehicle.Handle) != API.GetEntityRoutingBucket(officer.Handle) ||
                vehicle.Position.DistanceToSquared(officer.Position) > 2500f ||
                vehicle.Position.DistanceToSquared(point.Coords) > 400f || Math.Abs(z - vehicle.Position.Z) > 4f) { return; }

            int driver = API.GetPedInVehicleSeat(vehicle.Handle, -1);
            if (driver == 0 || !API.DoesEntityExist(driver) || API.IsPedAPlayer(driver)) { return; }
            _cfx.TaskVehiclePark(API.NetworkGetNetworkIdFromEntity(driver), vehicle.NetworkId, x, y, z, heading, 1, 2f, true);
        }
    }

    public sealed class LegacyPatrolMenu : Menu
    {
        private readonly IEntityService _entities;
        private readonly IPedStorageService _peds;
        private readonly ILocationService _locations;
        private readonly IIncidentService _incidents;
        private readonly IGameNotificationService _notify;
        private readonly IVehicleConfigService _vehicles;
        private readonly IConfigService _config;
        private static readonly Random Answers = new Random();
        private static LegacyPatrolMenu _actions;

        public LegacyPatrolMenu(IEntityService entities, IPedStorageService peds, ILocationService locations,
            IIncidentService incidents, IGameNotificationService notify, IVehicleConfigService vehicles, IConfigService config)
            : base("fivepd::legacyPatrol", "FivePD: Legacy patrol", "F6")
        {
            _entities = entities; _peds = peds; _locations = locations; _incidents = incidents; _notify = notify; _vehicles = vehicles;
            _config = config;
            _actions = this;
        }

        internal static void Reset() { _actions = null; }
        internal static void RouteFromKey(FPlayer player) { if (_actions != null) { _actions.RouteJail(player); } }
        internal static void JailFromKey(FPlayer player) { if (_actions != null) { _actions.DropOff(player); } }
        internal static void IdFromKey(FPlayer player) { if (_actions != null) { _actions.ShowId(player); } }
        internal static Ped FindDetainee(Ped officer) { return _actions == null ? null : _actions.DetainedNear(officer); }

        private static bool CanPatrol(FPlayer player)
        {
            if (player == null || !player.IsInDepartment()) { return false; }
            var user = player.User;
            return user != null && user.AccessFivePD;
        }

        internal static Ped Officer(FPlayer player)
        {
            if (player == null || !player.IsOnDuty || player.Unit == null || !CanPatrol(player)) { return null; }
            var source = player.GetUnderlyingPlayer();
            if (source == null || source.Character == null || source.Character.Handle == 0 ||
                !API.DoesEntityExist(source.Character.Handle) || API.GetEntityHealth(source.Character.Handle) <= 0) { return null; }
            return source.Character;
        }

        public override bool CanOpen(FPlayer player) { return CanPatrol(player); }

        protected override List<MenuItem> CreateItems()
        {
            var items = new List<MenuItem>
            {
                Button("Toggle duty", "Go on or off duty for your department.", ToggleDuty),
                Button("Toggle callout availability", "Start or stop receiving dispatch offers.", ToggleAvailability),
                Button("Route to jail", "Set a waypoint to the nearest drop-off with a detainee.", RouteJail),
                Button("Hand over detainee", "At the jail, hand over the nearest cuffed NPC.", DropOff),
                Button("View driving licence", "View the driving licence of the nearby stopped NPC.", ShowId),
                Button("Take a garage vehicle", "Collect a parked police vehicle at the station garage.", CollectGarage),
                Button("Reset garage fleet (admin)", "Replace idle garage vehicles without deleting occupied vehicles.", ResetGarages),
                Button("Adjust traffic stop", "Position the stopped vehicle using a marker.", BeginPark),
                Button("End traffic stop", "Complete the current traffic stop.", FinishStop),
                Button("Place / remove spike strip", "Stand by a configured police vehicle. Only one strip per officer.", ToggleSpike),
                Button("Refill health", "Refill health while off an active incident.", Refill),
                Button("Keep engine running", "Toggle for the current vehicle's driver.", ToggleEngine),
                Button("Cancel legacy assistance", "Cancel your current legacy assistance request.", CancelResponse)
            };
            var layout = PatrolLayout.Load();
            if (layout.Stations.Count != 0)
            {
                items.Add(Chooser("Station route", "Set a GPS route to a police station.", layout.Stations.Select(s => s.Name).ToList(),
                    (player, index) => Station(player, index, false)));
                if (layout.StationTeleport)
                {
                    items.Add(Chooser("Station teleport", "On foot and outside an active incident only.", layout.Stations.Select(s => s.Name).ToList(),
                        (player, index) => Station(player, index, true)));
                }
            }
            items.Add(Chooser("Legacy assistance", "Request a service for an eligible target nearby.", LegacyResponses.Names(), CallResponse));
            var catalog = ClassicPatrolCatalog.Load();
            if (catalog.Vehicles.Count > 0)
            {
                items.Add(Chooser("Classic patrol vehicles", "Use the original FivePD vehicle list. Rank and location rules apply.",
                    catalog.Vehicles.Select(entry => entry.Name).ToList(), SpawnClassicVehicle));
            }
            if (catalog.Loadouts.Count > 0)
            {
                items.Add(Chooser("Classic loadouts", "Use the original equipment. Rank and location rules apply.",
                    catalog.Loadouts.Select(entry => entry.Name).ToList(), GiveClassicLoadout));
            }
            foreach (var group in catalog.Groups)
            {
                items.Add(Chooser(group.Title, "Ask a nearby, managed NPC one of the original questions.",
                    group.Questions.Select(question => question.Prompt).ToList(), (player, index) => AskClassic(player, group, index)));
            }
            return items;
        }

        private bool CanUseSelector(Ped officer, MenusConfig.MenuConfig menu, LocationType type)
        {
            if (officer == null || menu == null || !menu.get_Enabled()) { return false; }
            if (menu.AccessEverywhere()) { return true; }
            if ((menu.AccessOnlyVehicle() || menu.AccessOnlyVehicleAndSpecificLocations()) && API.GetVehiclePedIsIn(officer.Handle, false) != 0)
            {
                return true;
            }
            return (menu.AccessOnlySpecificLocations() || menu.AccessOnlyVehicleAndSpecificLocations()) &&
                _locations.GetAll(type).Any(position => position.Position.DistanceToSquared(officer.Position) <= 25f);
        }

        private void SpawnClassicVehicle(FPlayer player, int index)
        {
            var officer = Officer(player);
            if (!CanUseSelector(officer, _config.GeneralConfig.get_Menu().get_VehicleSelector(), LocationType.VehicleSelector))
            {
                Tell(player, "You can't use the vehicle selector at this location or while off duty."); return;
            }
            var catalog = ClassicPatrolCatalog.Load();
            if (index < 0 || index >= catalog.Vehicles.Count) { return; }
            var option = catalog.Vehicles[index];
            var user = player.User;
            if (!catalog.Allows(option, user.DepartmentId ?? 0, user.Rank == null ? null : user.Rank.Name))
            {
                Tell(player, "This classic vehicle is not available for your department or rank."); return;
            }
            Tell(player, ClassicFleet.Spawn(user.Id, officer, option.Model, _entities));
        }

        private void GiveClassicLoadout(FPlayer player, int index)
        {
            var officer = Officer(player);
            if (!CanUseSelector(officer, _config.GeneralConfig.get_Menu().get_LoadoutSelector(), LocationType.LoadoutSelector))
            {
                Tell(player, "You can't use the loadout selector at this location or while off duty."); return;
            }
            var catalog = ClassicPatrolCatalog.Load();
            if (index < 0 || index >= catalog.Loadouts.Count) { return; }
            var option = catalog.Loadouts[index];
            var user = player.User;
            if (!catalog.Allows(option, user.DepartmentId ?? 0, user.Rank == null ? null : user.Rank.Name))
            {
                Tell(player, "This classic loadout is not available for your department or rank."); return;
            }
            var ped = FPed.FromFPlayer(player);
            foreach (var weapon in option.Weapons)
            {
                var hash = (FWeaponHash)API.GetHashKey(weapon.Model);
                ped.Weapons.Give(hash, weapon.Ammo, true, true);
                foreach (var component in weapon.Components) { ped.Weapons.AddComponentToWeapon(hash, unchecked((uint)API.GetHashKey(component))); }
            }
            Tell(player, "Classic loadout equipped.");
        }

        private void AskClassic(FPlayer player, ClassicPatrolCatalog.QuestionsGroup group, int index)
        {
            var officer = Officer(player);
            if (officer == null || !_config.GeneralConfig.get_Menu().get_Questioning().get_Enabled() || index < 0 || index >= group.Questions.Count) { return; }
            int bucket = API.GetEntityRoutingBucket(officer.Handle);
            bool traffic = group.Title == "Traffic stop questions";
            Ped target = null;
            if (traffic && player.Unit.TrafficStop != null)
            {
                var stopped = player.Unit.TrafficStop.Vehicle.GetUnderlyingVehicle;
                var driver = stopped == null || !API.DoesEntityExist(stopped.Handle) ? 0 : API.GetPedInVehicleSeat(stopped.Handle, -1);
                if (driver != 0 && API.DoesEntityExist(driver)) { target = new Ped(driver); }
            }
            else if (!traffic)
            {
                target = _entities.GetPedsInRangeOfEntity(officer, 36f).Where(ped => CanQuestion(ped, officer, bucket) &&
                    _peds.TryGetPed(ped.NetworkId) != null).OrderBy(ped => ped.Position.DistanceToSquared(officer.Position)).FirstOrDefault();
            }
            if (!CanQuestion(target, officer, bucket)) { Tell(player, "No eligible NPC is close enough to answer."); return; }
            var question = group.Questions[index];
            Tell(player, question.Prompt + " — " + question.Answers[Answers.Next(question.Answers.Count)]);
        }

        private static bool CanQuestion(Ped ped, Ped officer, int bucket)
        {
            return ped != null && API.DoesEntityExist(ped.Handle) && !API.IsPedAPlayer(ped.Handle) && API.GetEntityHealth(ped.Handle) > 0 &&
                API.GetEntityRoutingBucket(ped.Handle) == bucket && ped.Position.DistanceToSquared(officer.Position) <= 36f;
        }

        private static MenuButtonItem Button(string title, string description, Action<FPlayer> action)
        {
            var item = new MenuButtonItem(title, description);
            item.OnSelect += player => { action(player); return Task.CompletedTask; };
            return item;
        }

        private static MenuListItem Chooser(string title, string description, List<string> labels, Action<FPlayer, int> action)
        {
            var item = new MenuListItem(title, description, labels.Select(label => new MenuListOption(label)).ToList());
            item.OnSelect += (player, index) => { action(player, index); return Task.CompletedTask; };
            return item;
        }

        private IEnumerable<Vector3> JailPositions()
        {
            var custom = _locations.GetAll(LocationType.JailDropOff);
            return custom.Count == 0 ? PatrolLayout.Load().Jails.Select(point => point.Coords) : custom.Select(point => point.Position);
        }

        private void ToggleDuty(FPlayer player)
        {
            if (!CanPatrol(player)) { return; }
            player.DutyStatus.Value = player.IsOnDuty ? FDutyStatus.OffDuty : FDutyStatus.OnDuty;
            Tell(player, player.IsOnDuty ? "On duty." : "Off duty.");
        }

        private void ToggleAvailability(FPlayer player)
        {
            if (Officer(player) == null) { return; }
            var availability = player.Unit.Availability;
            availability.Value = availability.Value == FUnitAvailability.Receiving ?
                FUnitAvailability.NotReceiving : FUnitAvailability.Receiving;
            Tell(player, availability.Value == FUnitAvailability.Receiving ? "Receiving callouts." : "Not receiving callouts.");
        }

        private void ShowId(FPlayer player)
        {
            var officer = Officer(player);
            if (officer == null) { return; }
            int bucket = API.GetEntityRoutingBucket(officer.Handle);
            foreach (var ped in _entities.GetPedsInRangeOfEntity(officer, 25f)
                .Where(ped => !API.IsPedAPlayer(ped.Handle) && API.GetEntityRoutingBucket(ped.Handle) == bucket)
                .OrderBy(ped => ped.Position.DistanceToSquared(officer.Position)))
            {
                var target = _peds.TryGetPed(ped.NetworkId);
                if (target == null || !target.Stopped.Value || !target.HasGeneratedData.Value) { continue; }
                var data = _peds.GetPedData(target);
                var licence = data == null || data.Licenses == null ? null : data.GetLicense(PedLicenseType.Driving);
                if (licence == null) { Tell(player, "The NPC has no driving licence data."); return; }
                player.GetUnderlyingPlayer().TriggerEvent("fivepd:legacy:licence", data.Firstname + " " + data.Lastname,
                    data.Birthdate.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture), licence.Status.ToString(),
                    licence.ExpirationDate.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture));
                return;
            }
            Tell(player, "Stop a nearby NPC before viewing their licence.");
        }

        private void RouteJail(FPlayer player)
        {
            var officer = Officer(player);
            if (officer == null) { return; }
            if (DetainedNear(officer) == null) { Tell(player, "No detained NPC is nearby or in your vehicle."); return; }
            foreach (var location in JailPositions().OrderBy(position => position.DistanceToSquared(officer.Position)).Take(1))
            {
                player.GetUnderlyingPlayer().TriggerEvent("fivepd:legacy:waypoint", location.X, location.Y, location.Z, true);
                return;
            }
            Tell(player, "No jail drop-off is configured.");
        }

        private void DropOff(FPlayer player)
        {
            var officer = Officer(player);
            if (officer == null) { return; }
            if (!JailPositions().Any(position => position.DistanceToSquared(officer.Position) <= 144f))
            {
                Tell(player, "You are not within a jail drop-off point."); return;
            }
            var target = DetainedNear(officer);
            if (target == null) { Tell(player, "No detained NPC is nearby or in your vehicle."); return; }
            API.DeleteEntity(target.Handle);
            Tell(player, "Detainee handed over at the jail. File the arrest report in the MDT if needed.");
            player.GetUnderlyingPlayer().TriggerEvent("fivepd:legacy:clearJail");
        }

        private Ped DetainedNear(Ped officer)
        {
            int vehicle = API.GetVehiclePedIsIn(officer.Handle, false);
            if (vehicle != 0 && API.GetPedInVehicleSeat(vehicle, -1) == officer.Handle)
            {
                for (int seat = 0; seat < 12; seat++)
                {
                    var target = ValidDetainee(API.GetPedInVehicleSeat(vehicle, seat), officer);
                    if (target != null) { return target; }
                }
            }
            return _entities.GetPedsInRangeOfEntity(officer, 25f)
                .Where(ped => API.GetVehiclePedIsIn(ped.Handle, false) == 0)
                .OrderBy(ped => ped.Position.DistanceToSquared(officer.Position))
                .Select(ped => ValidDetainee(ped.Handle, officer)).FirstOrDefault(ped => ped != null);
        }

        private Ped ValidDetainee(int handle, Ped officer)
        {
            if (handle == 0 || !API.DoesEntityExist(handle) || API.IsPedAPlayer(handle) || API.GetEntityHealth(handle) <= 0 ||
                API.GetEntityRoutingBucket(handle) != API.GetEntityRoutingBucket(officer.Handle)) { return null; }
            FPed data = _peds.TryGetPed(API.NetworkGetNetworkIdFromEntity(handle));
            return data != null && data.Detained.Value && data.Stopped.Value ? data.GetUnderlyingPed : null;
        }

        private void CollectGarage(FPlayer player)
        {
            var officer = Officer(player);
            if (officer != null && !Garages.Collect(officer)) { Tell(player, "No parked garage vehicle is available within 15 m."); }
        }

        private void ResetGarages(FPlayer player)
        {
            if (!CanPatrol(player)) { return; }
            var user = player.User;
            if (user == null || !user.HasRole(UserRole.Admin)) { Tell(player, "Garage management is restricted to FivePD admins."); return; }
            Garages.Stop();
            Garages.Start(PatrolLayout.Load());
            Tell(player, "Idle garage vehicles reset. Occupied vehicles were not removed.");
        }

        private void Station(FPlayer player, int index, bool teleport)
        {
            var officer = Officer(player);
            var layout = PatrolLayout.Load();
            if (officer == null || index < 0 || index >= layout.Stations.Count) { return; }
            PatrolPoint point = layout.Stations[index];
            if (!teleport)
            {
                player.GetUnderlyingPlayer().TriggerEvent("fivepd:legacy:waypoint", point.X, point.Y, point.Z, false);
                return;
            }
            if (!layout.StationTeleport || _incidents.GetCurrentIncidentOfPlayer(player) != null ||
                API.GetVehiclePedIsIn(officer.Handle, false) != 0) { Tell(player, "Station teleport requires being on foot and clear of incidents."); return; }
            API.SetEntityCoords(officer.Handle, point.X, point.Y, point.Z, false, false, false, false);
        }

        private void BeginPark(FPlayer player)
        {
            var officer = Officer(player);
            if (officer == null) { return; }
            var stop = player.Unit.TrafficStop;
            if (stop == null || stop.Vehicle.GetUnderlyingVehicle == null) { Tell(player, "No active traffic stop."); return; }
            if (stop.Vehicle.GetUnderlyingVehicle.Position.DistanceToSquared(officer.Position) <= 2500f)
            {
                player.GetUnderlyingPlayer().TriggerEvent("fivepd:legacy:beginPark", stop.Vehicle.NetworkId);
            }
        }

        private void FinishStop(FPlayer player)
        {
            if (Officer(player) != null && player.Unit.TrafficStop != null) { _incidents.CompleteIncident(player.Unit.TrafficStop); }
        }

        private void ToggleSpike(FPlayer player)
        {
            var officer = Officer(player);
            if (officer == null) { return; }
            var models = _vehicles.GetAll(VehicleConfigType.Police).Select(config => API.GetHashKey(config.Model));
            Tell(player, RoadEquipment.Toggle(player.NetId, officer, _entities, models));
        }

        private void Refill(FPlayer player)
        {
            if (Officer(player) != null && _incidents.GetCurrentIncidentOfPlayer(player) == null)
            {
                player.GetUnderlyingPlayer().TriggerEvent("fivepd:legacy:refill");
            }
        }

        private void ToggleEngine(FPlayer player)
        {
            if (Officer(player) != null) { player.GetUnderlyingPlayer().TriggerEvent("fivepd:legacy:keepEngine"); }
        }

        private void CallResponse(FPlayer player, int index)
        {
            var officer = Officer(player);
            if (officer != null) { Tell(player, LegacyResponses.Request(player, officer, index, _entities, DetainedNear(officer))); }
        }

        private void CancelResponse(FPlayer player)
        {
            if (Officer(player) != null && LegacyResponses.Cancel(player.NetId)) { Tell(player, "Legacy assistance cancelled."); }
        }

        private void Tell(FPlayer player, string text)
        {
            _notify.Notify(player, new JObject { { "Title", "FivePD" }, { "Message", text } }.ToObject<GameNotificationOptions>());
        }
    }
}
