using System;
using System.Collections.Generic;
using System.Linq;
using Mono.Cecil;
using Mono.Cecil.Cil;

namespace FivePD.EnhancedCompat.Build
{
    internal static partial class PatchFivePDServer
    {
        private static void FixClientCompatibility(ModuleDefinition module, ModuleDefinition bridgeModule)
        {
            TypeDefinition bridge = bridgeModule.GetType("FivePD.EnhancedCompat.ClientCompatibility");
            TypeDefinition values = bridgeModule.GetType("FivePD.EnhancedCompat.CompatibilityValues");
            TypeDefinition logger = module.GetType("FivePD.Client.Services.LoggerService");
            ILProcessor il = ResetBody(logger.Methods.Single(method => method.Name == "LogToConsole"));
            il.Emit(OpCodes.Ldarg_1);
            il.Emit(OpCodes.Ldarg_2);
            il.Emit(OpCodes.Ldarg_3);
            il.Emit(OpCodes.Call, ImportBridgeMethod(module, bridge, "Log"));
            il.Emit(OpCodes.Ret);

            FixLocalizationLookup(module, values);
            FixClientStateObservables(module, values);
            UseDictionaryEventPayloads(module);
            FixMenuInput(module, bridge);
            WaitForMountedNui(module, bridge);
            RegisterNetworkReplyBeforeSending(module);
            FixClientDisposal(module, bridge);
            FixGameplayClient(module, bridge);
            module.AssemblyReferences.Single(reference => reference.Name == "Newtonsoft.Json")
                .Version = new Version(13, 0, 0, 0);
            module.AssemblyReferences.Remove(
                module.AssemblyReferences.Single(reference => reference.Name == "Microsoft.CSharp"));
        }

        private static void FixClientStateObservables(ModuleDefinition module, TypeDefinition bridge)
        {
            TypeDefinition observable = module.GetType("FivePD.Common.Models.FStateBagObservable`1");
            TypeReference valueType = observable.GenericParameters.Single();
            MethodDefinition constructor = observable.Methods.Single(method => method.IsConstructor);
            FieldReference key = constructor.Body.Instructions.Where(instruction => instruction.OpCode == OpCodes.Stfld)
                .Select(instruction => (FieldReference)instruction.Operand).Single(field => field.Name == "_key");
            FieldReference state = constructor.Body.Instructions.Where(instruction => instruction.OpCode == OpCodes.Stfld)
                .Select(instruction => (FieldReference)instruction.Operand).Single(field => field.Name == "_stateBag");
            var fallback = new FieldDefinition("_defaultValue", FieldAttributes.Private | FieldAttributes.InitOnly, valueType);
            observable.Fields.Add(fallback);
            var fallbackReference = new FieldReference(fallback.Name, valueType, state.DeclaringType);

            ILProcessor il = constructor.Body.GetILProcessor();
            Instruction afterWrite = constructor.Body.Instructions.Single(instruction =>
            {
                MethodReference call = instruction.Operand as MethodReference;
                return call != null && call.DeclaringType.FullName == "CitizenFX.Core.StateBag" &&
                    call.Name == "set_Item";
            }).Next;
            Instruction afterKey = constructor.Body.Instructions.Single(instruction => instruction.OpCode == OpCodes.Stfld &&
                ((FieldReference)instruction.Operand).Name == "_key").Next;
            for (Instruction current = afterKey; current != afterWrite;)
            {
                Instruction next = current.Next;
                il.Remove(current);
                current = next;
            }
            // Defaults are local fallbacks. Only the server writes the replicated FivePD state.
            il.InsertBefore(afterWrite, il.Create(OpCodes.Ldarg_0));
            il.InsertBefore(afterWrite, il.Create(OpCodes.Ldarg_3));
            il.InsertBefore(afterWrite, il.Create(OpCodes.Stfld, fallbackReference));

            MethodDefinition getter = observable.Methods.Single(method => method.Name == "get_Value");
            il = ResetBody(getter);
            il.Emit(OpCodes.Ldarg_0);
            il.Emit(OpCodes.Ldfld, state);
            il.Emit(OpCodes.Ldarg_0);
            il.Emit(OpCodes.Ldfld, key);
            il.Emit(OpCodes.Ldarg_0);
            il.Emit(OpCodes.Ldfld, fallbackReference);
            il.Emit(OpCodes.Call, CloseClientMethod(ImportBridgeMethod(module, bridge, "ReadState"), valueType));
            il.Emit(OpCodes.Ret);

            MethodDefinition handler = observable.Methods.Single(method => method.Name == "<ListenForStateChanges>b__15_0");
            MethodDefinition observerMethod = observable.Methods.Single(method => method.Name == "NotifyObservers");
            var notify = new MethodReference(observerMethod.Name, observerMethod.ReturnType, state.DeclaringType)
            {
                HasThis = true
            };
            notify.Parameters.Add(new ParameterDefinition(valueType));
            il = ResetBody(handler);
            handler.Body.InitLocals = true;
            var result = new VariableDefinition(valueType);
            handler.Body.Variables.Add(result);
            Instruction done = il.Create(OpCodes.Ret);
            il.Emit(OpCodes.Ldarg_3);
            il.Emit(OpCodes.Ldloca, result);
            il.Emit(OpCodes.Call, CloseClientMethod(ImportBridgeMethod(module, bridge, "TryReadState"), valueType));
            il.Emit(OpCodes.Brfalse_S, done);
            il.Emit(OpCodes.Ldarg_0);
            il.Emit(OpCodes.Ldloc, result);
            il.Emit(OpCodes.Call, notify);
            il.Append(done);

            MovePlayerCacheRegistrationAfterStateInitialization(module);
        }

        private static void MovePlayerCacheRegistrationAfterStateInitialization(ModuleDefinition module)
        {
            TypeDefinition player = module.GetType("FivePD.Client.Models.FPlayer");
            MethodDefinition constructor = player.Methods.Single(method => method.IsConstructor && !method.IsStatic);
            Instruction cache = constructor.Body.Instructions.Single(instruction =>
                instruction.OpCode == OpCodes.Ldsfld && ((FieldReference)instruction.Operand).Name == "CachedPlayers");
            Instruction loadPlayer = cache.Next;
            Instruction addPlayer = loadPlayer.Next;
            var addMethod = addPlayer.Operand as MethodReference;
            if (loadPlayer.OpCode != OpCodes.Ldarg_0 || addMethod == null || addMethod.Name != "Add")
            {
                throw new InvalidOperationException("The FivePD player cache registration changed.");
            }
            Instruction done = constructor.Body.Instructions.Single(instruction => instruction.OpCode == OpCodes.Ret);
            ILProcessor il = constructor.Body.GetILProcessor();
            foreach (Instruction instruction in new[] { cache, loadPlayer, addPlayer })
            {
                il.Remove(instruction);
                il.InsertBefore(done, instruction);
            }
        }

        private static void UseDictionaryEventPayloads(ModuleDefinition module)
        {
            var dictionary = new GenericInstanceType(module.ImportReference(typeof(IDictionary<,>)));
            dictionary.GenericArguments.Add(module.TypeSystem.String);
            dictionary.GenericArguments.Add(module.TypeSystem.Object);

            // These payloads are passed through as maps by the Enhanced event runtime.
            foreach (TypeDefinition type in module.Types.SelectMany(AllTypes))
            {
                foreach (FieldDefinition field in type.Fields)
                {
                    field.FieldType = NuiCallbackType(field.FieldType, dictionary);
                }
                foreach (MethodDefinition method in type.Methods)
                {
                    foreach (ParameterDefinition parameter in method.Parameters)
                    {
                        parameter.ParameterType = NuiCallbackType(parameter.ParameterType, dictionary);
                    }
                    if (!method.HasBody)
                    {
                        continue;
                    }
                    foreach (Instruction instruction in method.Body.Instructions)
                    {
                        var field = instruction.Operand as FieldReference;
                        if (field != null && !(field is FieldDefinition))
                        {
                            field.FieldType = NuiCallbackType(field.FieldType, dictionary);
                        }
                        var called = instruction.Operand as MethodReference;
                        var generic = called as GenericInstanceMethod;
                        if (generic != null)
                        {
                            for (int i = 0; i < generic.GenericArguments.Count; i++)
                            {
                                generic.GenericArguments[i] = NuiCallbackType(generic.GenericArguments[i], dictionary);
                            }
                            called = generic.ElementMethod;
                        }
                        if (called != null && !(called is MethodDefinition))
                        {
                            // Delegate constructors carry Action<ExpandoObject, CallbackDelegate> in the declaring type.
                            NuiCallbackType(called.DeclaringType, dictionary);
                        }
                    }
                }
            }
        }

        private static TypeReference NuiCallbackType(TypeReference type, TypeReference dictionary)
        {
            if (type.FullName == "System.Dynamic.ExpandoObject")
            {
                return dictionary;
            }
            var generic = type as GenericInstanceType;
            if (generic != null)
            {
                for (int i = 0; i < generic.GenericArguments.Count; i++)
                {
                    generic.GenericArguments[i] = NuiCallbackType(generic.GenericArguments[i], dictionary);
                }
            }
            return type;
        }

        private static void RegisterNetworkReplyBeforeSending(ModuleDefinition module)
        {
            TypeDefinition network = module.GetType("FivePD.Client.Services.NetworkEventService");
            MethodDefinition request = network.Methods.Single(method => method.Name == "TriggerServerEvent");
            Instruction registerReply = request.Body.Instructions.Single(instruction =>
                Calls(instruction, "CitizenFX.Core.EventHandlerDictionary", "set_Item"));
            Instruction send = request.Body.Instructions.TakeWhile(instruction => instruction != registerReply)
                .Single(instruction => Calls(instruction, "CitizenFX.Core.BaseScript", "TriggerServerEvent"));
            Instruction eventName = send.Previous.Previous;
            Instruction payload = send.Previous;
            Instruction finish = registerReply.Next;
            if (eventName.OpCode != OpCodes.Ldarg_1 || payload.OpCode != OpCodes.Ldloc_S ||
                finish.OpCode != OpCodes.Ret)
            {
                throw new InvalidOperationException("The FivePD network request layout changed.");
            }

            ILProcessor il = request.Body.GetILProcessor();
            foreach (Instruction instruction in new[] { eventName, payload, send })
            {
                il.Remove(instruction);
                il.InsertBefore(finish, instruction);
            }
        }

        private static void FixMenuInput(ModuleDefinition module, TypeDefinition bridge)
        {
            TypeDefinition menus = module.GetType("FivePD.Client.Services.MenuService");
            MethodDefinition register = menus.Methods.Single(method => method.Name == "RegisterItemActions");
            MethodReference adapter = ImportBridgeMethod(module, bridge, "BindMenuInput");
            TypeReference dictionary = ((GenericInstanceType)adapter.ReturnType).GenericArguments[0];
            ILProcessor il = register.Body.GetILProcessor();
            var callbacks = register.Body.Instructions.Where(instruction =>
                Calls(instruction, "FivePD.Client.Extensions.EventHandlerDictionaryExtensions", "AddUIEvent")).ToArray();
            if (callbacks.Length != 4)
            {
                throw new InvalidOperationException("The FivePD menu callback layout changed.");
            }
            foreach (Instruction callback in callbacks)
            {
                var previous = (GenericInstanceMethod)callback.Operand;
                il.InsertBefore(callback, il.Create(OpCodes.Call,
                    CloseClientMethod(adapter, previous.GenericArguments.Single())));
                callback.Operand = CloseClientMethod(previous.ElementMethod, dictionary);
            }
        }

        private static void FixGameplayClient(ModuleDefinition module, TypeDefinition bridge)
        {
            TypeDefinition pedService = module.GetType("FivePD.Client.Services.PedService");
            MethodDefinition invoke = pedService.NestedTypes.Single(type =>
                type.Name.StartsWith("<InvokeMethod>d__", StringComparison.Ordinal)).Methods.Single(method => method.Name == "MoveNext");
            Instruction place = invoke.Body.Instructions.Single(instruction => Calls(instruction, "CitizenFX.Core.Ped", "SetIntoVehicle"));
            Instruction vehicle = invoke.Body.Instructions.Single(instruction => Calls(instruction, "CitizenFX.Core.Entity", "FromNetworkId"));
            if (vehicle.Next.OpCode != OpCodes.Isinst || ((TypeReference)vehicle.Next.Operand).FullName != "CitizenFX.Core.Vehicle")
            {
                throw new InvalidOperationException("The FivePD NPC seating layout changed.");
            }
            vehicle.Next.OpCode = OpCodes.Nop;
            vehicle.Next.Operand = null;
            vehicle.OpCode = OpCodes.Nop;
            vehicle.Operand = null;
            place.OpCode = OpCodes.Call;
            place.Operand = ImportBridgeMethod(module, bridge, "SeatNetworkPedAsync");
            invoke.Body.GetILProcessor().InsertAfter(place, Instruction.Create(OpCodes.Pop));

            TypeDefinition entities = module.GetType("FivePD.Client.Services.EntityService");
            var nearest = entities.Methods.Single(method => method.Name == "GetClosestEntityToPlayer");
            Instruction boxedId = nearest.Body.Instructions.Single(instruction => instruction.OpCode == OpCodes.Box);
            boxedId.OpCode = OpCodes.Call;
            boxedId.Operand = ImportBridgeMethod(module, bridge, "FormatNetworkId");

            TypeDefinition controls = module.GetType("FivePD.Client.Services.ControlService");
            MethodDefinition registration = controls.Methods.Single(method =>
                method.Name == "InternalRegisterKeybind" && method.Parameters.Count == 6);
            foreach (Instruction call in registration.Body.Instructions.Where(instruction =>
                Calls(instruction, "CitizenFX.Core.Native.API", "RegisterCommand")).ToArray())
            {
                Instruction convert = call.Previous.Previous;
                if (!Calls(convert, "CitizenFX.Core.Native.InputArgument", "op_Implicit"))
                {
                    throw new InvalidOperationException("The FivePD control registration layout changed.");
                }
                convert.OpCode = OpCodes.Nop;
                convert.Operand = null;
                call.Operand = ImportBridgeMethod(module, bridge, "RegisterGameplayCommand");
            }
            foreach (Instruction cancel in controls.NestedTypes.SelectMany(type => type.Methods)
                .Where(method => method.HasBody && method.Name.StartsWith("<InternalRegisterKeybind>b__", StringComparison.Ordinal))
                .SelectMany(method => method.Body.Instructions)
                .Where(instruction => Calls(instruction, "CitizenFX.Core.Native.API", "CancelEvent")))
            {
                cancel.OpCode = OpCodes.Nop;
                cancel.Operand = null;
            }

            TypeDefinition interaction = module.GetType("FivePD.Client.Services.InteractionService");
            MethodDefinition alert = interaction.Methods.Single(method => method.Name == "TryAlertVehicle");
            Instruction[] searches = alert.Body.Instructions.Where(instruction =>
                Calls(instruction, "CitizenFX.Core.World", "GetAllVehicles")).ToArray();
            if (searches.Length != 2)
            {
                throw new InvalidOperationException("The FivePD pursuit target layout changed.");
            }
            searches[1].Operand = ImportBridgeMethod(module, bridge, "TrafficVehicles");

            TypeDefinition vehicles = module.GetType("FivePD.Client.Services.VehicleService");
            MethodDefinition generate = vehicles.Methods.Single(method => method.Name == "GenerateVehicle");
            foreach (Instruction read in generate.Body.Instructions.Where(instruction =>
                Calls(instruction, "CitizenFX.Core.Vehicle", "get_Occupants")))
            {
                read.OpCode = OpCodes.Call;
                read.Operand = ImportBridgeMethod(module, bridge, "VehicleOccupants");
            }

            TypeDefinition cfx = module.GetType("FivePD.Client.Services.CfxService");
            Instruction cuff = AllTypes(cfx).SelectMany(type => type.Methods).Where(method => method.HasBody)
                .SelectMany(method => method.Body.Instructions).Single(instruction =>
                    Calls(instruction, "CitizenFX.Core.Native.API", "SetEnableHandcuffs"));
            cuff.Operand = ImportBridgeMethod(module, bridge, "ApplyHandcuffs");

            TypeDefinition location = module.GetType("FivePD.Client.Services.LocationService");
            MethodDefinition update = location.Methods.Single(method => method.Name == "OnLocationUpdate");
            MethodReference setter = (MethodReference)update.Body.Instructions.Single(instruction =>
                Calls(instruction, location.FullName, "set_Locations")).Operand;
            MethodDefinition constructor = location.Methods.Single(method => method.IsConstructor);
            var listCtor = new MethodReference(".ctor", module.TypeSystem.Void, setter.Parameters[0].ParameterType)
                { HasThis = true };
            var locIl = constructor.Body.GetILProcessor();
            Instruction end = constructor.Body.Instructions.Last();
            locIl.InsertBefore(end, locIl.Create(OpCodes.Ldarg_0));
            locIl.InsertBefore(end, locIl.Create(OpCodes.Newobj, listCtor));
            locIl.InsertBefore(end, locIl.Create(OpCodes.Call, setter));
            locIl = update.Body.GetILProcessor();
            end = update.Body.Instructions.Last();
            locIl.InsertBefore(end, locIl.Create(OpCodes.Ldarg_1));
            locIl.InsertBefore(end, locIl.Create(OpCodes.Call, ImportBridgeMethod(module, bridge, "SetLocationHints")));

            TypeDefinition markers = module.GetType("FivePD.Client.Services.MarkerService");
            MethodDefinition draw = markers.Methods.Single(method => method.Name == "DrawMarkersAsync");
            ILProcessor markerIl = draw.Body.GetILProcessor();
            markerIl.InsertBefore(draw.Body.Instructions.First(), markerIl.Create(OpCodes.Call,
                ImportBridgeMethod(module, bridge, "ShowLocationHint")));
        }

        private static void WaitForMountedNui(ModuleDefinition module, TypeDefinition bridge)
        {
            TypeDefinition ui = module.GetType("FivePD.Client.Services.UIManagerService");
            MethodDefinition init = ui.Methods.Single(method => method.Name == "OnInit");
            var probe = (MethodDefinition)init.Body.Instructions.Single(instruction =>
                instruction.OpCode == OpCodes.Ldftn).Operand;
            FieldReference eventHandlers = (FieldReference)init.Body.Instructions.Single(instruction =>
                instruction.OpCode == OpCodes.Ldfld).Operand;
            Instruction register = init.Body.Instructions.Single(instruction =>
                Calls(instruction, "FivePD.Client.Extensions.EventHandlerDictionaryExtensions", "AddUIEvent"));
            var callbackConstructor = (MethodReference)register.Previous.Operand;
            FieldDefinition uiReady = ui.Fields.Single(field => field.Name == "_uiReady");
            Instruction markReady = probe.Body.Instructions.Single(instruction =>
                instruction.OpCode == OpCodes.Stfld && instruction.Operand == uiReady);
            Instruction start = markReady.Previous.Previous;
            Instruction check = probe.Body.Instructions.Single(instruction =>
                Calls(instruction, ui.FullName, "CheckAndTriggerWelcomeModal"));
            Instruction finish = check.Next;
            var mounted = new MethodDefinition("OnNuiMounted",
                MethodAttributes.Private | MethodAttributes.HideBySig, module.TypeSystem.Void) { HasThis = true };
            foreach (ParameterDefinition parameter in probe.Parameters)
            {
                mounted.Parameters.Add(new ParameterDefinition(parameter.Name, parameter.Attributes, parameter.ParameterType));
            }
            ui.Methods.Add(mounted);

            var probeIl = probe.Body.GetILProcessor();
            var mountedIl = mounted.Body.GetILProcessor();
            for (Instruction current = start; current != finish;)
            {
                Instruction next = current.Next;
                probeIl.Remove(current);
                mountedIl.Append(current);
                current = next;
            }
            MethodReference reply = (MethodReference)probe.Body.Instructions.Single(instruction =>
                Calls(instruction, "CitizenFX.Core.CallbackDelegate", "Invoke")).Operand;
            mountedIl.Emit(OpCodes.Ldarg_0);
            mountedIl.Emit(OpCodes.Ldfld, ui.Fields.Single(field => field.Name == "_serverBootstrapped"));
            mountedIl.Emit(OpCodes.Call, ImportBridgeMethod(module, bridge, "ReplayNuiBootstrap"));
            mountedIl.Emit(OpCodes.Ldarg_2);
            mountedIl.Emit(OpCodes.Ldc_I4_1);
            mountedIl.Emit(OpCodes.Newarr, module.TypeSystem.Object);
            mountedIl.Emit(OpCodes.Dup);
            mountedIl.Emit(OpCodes.Ldc_I4_0);
            mountedIl.Emit(OpCodes.Ldc_I4_1);
            mountedIl.Emit(OpCodes.Box, module.TypeSystem.Boolean);
            mountedIl.Emit(OpCodes.Stelem_Ref);
            mountedIl.Emit(OpCodes.Callvirt, reply);
            mountedIl.Emit(OpCodes.Pop);
            mountedIl.Emit(OpCodes.Ret);

            var initIl = init.Body.GetILProcessor();
            Instruction done = init.Body.Instructions.Single(instruction => instruction.OpCode == OpCodes.Ret);
            initIl.InsertBefore(done, initIl.Create(OpCodes.Ldarg_0));
            initIl.InsertBefore(done, initIl.Create(OpCodes.Ldfld, eventHandlers));
            initIl.InsertBefore(done, initIl.Create(OpCodes.Ldstr, "fivepd:ui:mounted"));
            initIl.InsertBefore(done, initIl.Create(OpCodes.Ldarg_0));
            initIl.InsertBefore(done, initIl.Create(OpCodes.Ldftn, mounted));
            initIl.InsertBefore(done, initIl.Create(OpCodes.Newobj, callbackConstructor));
            initIl.InsertBefore(done, initIl.Create(OpCodes.Call, (MethodReference)register.Operand));

            var reopen = new MethodDefinition("ToggleWelcomeFromCommand",
                MethodAttributes.Private | MethodAttributes.HideBySig, module.TypeSystem.Void) { HasThis = true };
            ui.Methods.Add(reopen);
            ILProcessor reopenIl = reopen.Body.GetILProcessor();
            Instruction end = reopenIl.Create(OpCodes.Ret);
            reopenIl.Emit(OpCodes.Ldarg_0);
            reopenIl.Emit(OpCodes.Ldfld, uiReady);
            reopenIl.Emit(OpCodes.Brfalse_S, end);
            reopenIl.Emit(OpCodes.Ldarg_0);
            reopenIl.Emit(OpCodes.Ldstr, "fivepd:ui:view:welcomeModal");
            reopenIl.Emit(OpCodes.Ldstr, string.Empty);
            reopenIl.Emit(OpCodes.Call, ui.Methods.Single(method => method.Name == "ToggleView"));
            reopenIl.Append(end);
            var actionConstructor = new MethodReference(".ctor", module.TypeSystem.Void,
                module.ImportReference(typeof(Action))) { HasThis = true };
            actionConstructor.Parameters.Add(new ParameterDefinition(module.TypeSystem.Object));
            actionConstructor.Parameters.Add(new ParameterDefinition(module.TypeSystem.IntPtr));
            initIl.InsertBefore(done, initIl.Create(OpCodes.Ldstr, "fivepd_welcome"));
            initIl.InsertBefore(done, initIl.Create(OpCodes.Ldarg_0));
            initIl.InsertBefore(done, initIl.Create(OpCodes.Ldftn, reopen));
            initIl.InsertBefore(done, initIl.Create(OpCodes.Newobj, actionConstructor));
            initIl.InsertBefore(done, initIl.Create(OpCodes.Ldc_I4_0));
            initIl.InsertBefore(done, initIl.Create(OpCodes.Call, ImportBridgeMethod(module, bridge, "RegisterGameplayCommand")));
        }

        private static void FixClientDisposal(ModuleDefinition module, TypeDefinition bridge)
        {
            TypeDefinition provider = module.GetType("FivePD.Client.Injection.ServiceProvider");
            MethodDefinition dispose = provider.Methods.Single(method => method.Name == "Dispose" && method.HasParameters);
            Instruction resolve = dispose.Body.Instructions.Single(instruction =>
            {
                var call = instruction.Operand as GenericInstanceMethod;
                return call != null && call.Name == "ResolveAll";
            });
            TypeReference onDestroy = ((GenericInstanceMethod)resolve.Operand).GenericArguments.Single();
            ILProcessor il = dispose.Body.GetILProcessor();
            il.InsertBefore(resolve, il.Create(OpCodes.Ldfld, provider.Fields.Single(field => field.Name == "_instances")));
            resolve.Operand = CloseClientMethod(ImportBridgeMethod(module, bridge, "ExistingServices"), onDestroy);
        }

        private static GenericInstanceMethod CloseClientMethod(MethodReference method, TypeReference argument)
        {
            var instance = new GenericInstanceMethod(method);
            instance.GenericArguments.Add(argument);
            return instance;
        }
    }
}
