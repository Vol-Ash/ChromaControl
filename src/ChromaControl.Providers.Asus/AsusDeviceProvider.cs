// Licensed to the Chroma Control Contributors under one or more agreements.
// The Chroma Control Contributors licenses this file to you under the MIT license.
// See the LICENSE file in the project root for more information.

using System.Collections.Generic;
using System.Diagnostics;
using System.Threading;
using AuraServiceLib;
using ChromaControl.Abstractions;
using Microsoft.Extensions.Logging;

namespace ChromaControl.Providers.Asus
{
    /// <summary>
    /// The Asus device provider
    /// </summary>
    public class AsusDeviceProvider : IDeviceProvider
    {
        /// <summary>
        /// The provider name
        /// </summary>
        public string Name => "Asus";

        /// <summary>
        /// The devices the provider has
        /// </summary>
        public IEnumerable<IDevice> Devices => _devices;

        private readonly EventWaitHandle _reclaim = new EventWaitHandle(false,
            EventResetMode.AutoReset, @"Local\ChromaAuraReclaim014-" + System.Environment.ProcessId);

        private RegisteredWaitHandle _reclaimRegistration;

        private int _reclaiming;

        private void OnReclaimSignal(object state, bool timedOut)
        {
            if (timedOut) return;
            if (Interlocked.Exchange(ref _reclaiming, 1) != 0) return;
            try
            {
                _sdk.SwitchMode();
            }
            catch (System.Runtime.InteropServices.COMException ex)
            {
                _logger.LogError(ex, "Aura control request failed");
            }
            finally
            {
                Interlocked.Exchange(ref _reclaiming, 0);
            }
        }

        /// <summary>
        /// The devices the provider has
        /// </summary>
        private readonly List<AsusDevice> _devices;

        /// <summary>
        /// The provider sdk
        /// </summary>
        private readonly IAuraSdk _sdk;

        /// <summary>
        /// If the provider is in exclusive mode
        /// </summary>
        private readonly bool _inExclusiveMode;

        /// <summary>
        /// The logger
        /// </summary>
        private readonly ILogger<AsusDeviceProvider> _logger;

        /// <summary>
        /// Creates an Asus device provider
        /// </summary>
        /// <param name="logger">The logger</param>
        public AsusDeviceProvider(ILogger<AsusDeviceProvider> logger)
        {
            _devices = new List<AsusDevice>();
            _sdk = new AuraSdk();
            _inExclusiveMode = false;
            _logger = logger;
        }

        /// <summary>
        /// Initializes the provider
        /// </summary>
        public void Initialize()
        {
            PerformHealthCheck();

            TraceStartup("wait=0");

            foreach (IAuraSyncDevice device in _sdk.Enumerate(0))
            {
                var found = new AsusDevice(device, _logger);
                _devices.Add(found);
            }
            TraceStartup("devices=" + string.Join(" | ", _devices.ConvertAll(device => device.Name + " [" + device.NumberOfLights + "]")));
            if (_reclaimRegistration == null)
            {
                _reclaimRegistration = ThreadPool.RegisterWaitForSingleObject(_reclaim, OnReclaimSignal, null, Timeout.Infinite, false);
            }
        }

        /// <summary>
        /// Performs a health check on the provider
        /// </summary>
        public void PerformHealthCheck()
        {
            var lightingServiceRunning = Process.GetProcessesByName("LightingService").Length != 0;

            while (!lightingServiceRunning)
            {
                Thread.Sleep(1000);
                lightingServiceRunning = Process.GetProcessesByName("LightingService").Length != 0;
            }
        }

        /// <summary>
        /// Requests exclusive control over the provider
        /// </summary>
        private static void TraceStartup(string message)
        {
            try
            {
                string path = System.IO.Path.Combine(System.AppContext.BaseDirectory, "last-enumeration.txt");
                var line = System.DateTimeOffset.Now.ToString("o") + " pid=" + System.Environment.ProcessId + " " + message + System.Environment.NewLine;
                if (message.StartsWith("wait=")) System.IO.File.WriteAllText(path, line);
                else System.IO.File.AppendAllText(path, line);
            }
            catch (System.IO.IOException) { }
            catch (System.UnauthorizedAccessException) { }
        }

        public void RequestControl()
        {
            if (!_inExclusiveMode)
                _sdk.SwitchMode();
        }

        /// <summary>
        /// Releases exclusive control over the provider
        /// </summary>
        public void ReleaseControl()
        {
            if (_inExclusiveMode)
                _sdk.SwitchMode();
        }
    }
}
