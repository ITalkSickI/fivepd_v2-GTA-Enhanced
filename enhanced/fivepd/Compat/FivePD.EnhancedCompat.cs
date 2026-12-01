using System;
using System.Collections.Generic;
using CitizenFX.Core;
using FivePD.Server;
using FivePD.Server.EntityWrappers;
using FivePD.Server.Interfaces;
using FivePD.Server.Models;
using FivePD.Server.Services;

namespace FivePD.EnhancedCompat
{
    /// <summary>
    /// Bridges FivePD 2.0's Legacy player lifetime assumptions to Enhanced.
    /// Enhanced can reuse a disconnected player's server ID immediately. The
    /// original FivePD assembly keeps FPlayer instances forever, so a reused ID
    /// otherwise inherits the previous player's cached state and unit.
    /// </summary>
    public sealed class EnhancedCompatibility : BaseScript
    {
        public EnhancedCompatibility()
        {
            EventHandlers["playerDropped"] +=
                new Action<Player, string, string, uint>(OnPlayerDropped);

            Debug.WriteLine(
                "[FivePD:Enhanced] Player lifetime compatibility enabled.");
        }

        private static void OnPlayerDropped(
            [FromSource] Player player,
            string reason,
            string resourceName,
            uint clientDropReason)
        {
            if (player == null || string.IsNullOrEmpty(player.Handle))
            {
                return;
            }

            try
            {
                FPlayer cachedPlayer = FindCachedPlayer(player.Handle);
                if (cachedPlayer == null)
                {
                    return;
                }

                RemoveOwnedSpeedZones(cachedPlayer);
                RemovePlayerMarkers(player.Handle);
                RemovePlayerFromUnit(cachedPlayer);
                ForcePruneUnits(player.Handle);
                DisposePlayerObservables(cachedPlayer);
                FPlayer.CachedPlayers.Remove(cachedPlayer);

                Debug.WriteLine(
                    "[FivePD:Enhanced] Released cached state for disconnected player {0}.",
                    player.Handle);
            }
            catch (Exception exception)
            {
                Debug.WriteLine(
                    "[FivePD:Enhanced] Disconnect cleanup failed for player {0}: {1}",
                    player.Handle,
                    exception);
            }
        }

        private static FPlayer FindCachedPlayer(string netId)
        {
            for (int index = 0; index < FPlayer.CachedPlayers.Count; index++)
            {
                FPlayer candidate = FPlayer.CachedPlayers[index];
                if (string.Equals(
                    candidate.NetId,
                    netId,
                    StringComparison.Ordinal))
                {
                    return candidate;
                }
            }

            return null;
        }

        private static void RemovePlayerFromUnit(FPlayer cachedPlayer)
        {
            try
            {
                IUnitManagerService manager =
                    ServiceLocator.GetService(typeof(IUnitManagerService))
                    as IUnitManagerService;

                if (manager != null)
                {
                    manager.RemovePlayerFromUnit(cachedPlayer);
                }
            }
            catch (Exception exception)
            {
                // Unit.RemovePlayer removes the member before updating its
                // state bag. On Enhanced that final update can fail after the
                // entity disappeared, so the forced prune below is still run.
                Debug.WriteLine(
                    "[FivePD:Enhanced] Normal unit cleanup needed fallback: {0}",
                    exception);
            }
        }

        private static void ForcePruneUnits(string netId)
        {
            UnitService unitService =
                ServiceLocator.GetService(typeof(UnitService)) as UnitService;
            if (unitService == null)
            {
                return;
            }

            for (int unitIndex = unitService._units.Count - 1;
                unitIndex >= 0;
                unitIndex--)
            {
                Unit unit = unitService._units[unitIndex];
                for (int playerIndex = unit._players.Count - 1;
                    playerIndex >= 0;
                    playerIndex--)
                {
                    if (string.Equals(
                        unit._players[playerIndex].NetId,
                        netId,
                        StringComparison.Ordinal))
                    {
                        unit._players.RemoveAt(playerIndex);
                    }
                }

                if (unit._players.Count == 0)
                {
                    unitService._units.RemoveAt(unitIndex);
                }
            }
        }

        private static void RemoveOwnedSpeedZones(FPlayer cachedPlayer)
        {
            SceneManagementService service =
                ServiceLocator.GetService(typeof(SceneManagementService))
                as SceneManagementService;
            if (service == null)
            {
                return;
            }

            List<Guid> ownedZoneIds = new List<Guid>();
            foreach (KeyValuePair<Guid,
                SceneManagementService.SpeedZoneWithPlayer> zone
                in service._speedZones)
            {
                if (ReferenceEquals(zone.Value.EnhancedPlayer, cachedPlayer))
                {
                    ownedZoneIds.Add(zone.Key);
                }
            }

            for (int index = 0; index < ownedZoneIds.Count; index++)
            {
                service.DeleteSpeedZone(ownedZoneIds[index]);
            }
        }

        private static void RemovePlayerMarkers(string netId)
        {
            MarkerService service =
                ServiceLocator.GetService(typeof(MarkerService))
                as MarkerService;
            if (service == null)
            {
                return;
            }

            List<Guid> markerIds = new List<Guid>();
            foreach (KeyValuePair<string, Player> marker in service._markers)
            {
                Guid markerId;
                if (marker.Value != null &&
                    string.Equals(
                        marker.Value.Handle,
                        netId,
                        StringComparison.Ordinal) &&
                    Guid.TryParse(marker.Key, out markerId))
                {
                    markerIds.Add(markerId);
                }
            }

            for (int index = 0; index < markerIds.Count; index++)
            {
                service.RemoveMarker(markerIds[index]);
            }
        }

        private static void DisposePlayerObservables(FPlayer cachedPlayer)
        {
            cachedPlayer.DutyStatus.Dispose();
            cachedPlayer.Dispatcher.Dispose();
            cachedPlayer.UnitCallsign.Dispose();
            cachedPlayer.ClearCache();
        }
    }
}
