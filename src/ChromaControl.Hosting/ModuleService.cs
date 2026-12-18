// Licensed to the Chroma Control Contributors under one or more agreements.
// The Chroma Control Contributors licenses this file to you under the MIT license.
// See the LICENSE file in the project root for more information.

using System;
using System.Drawing;
using System.Linq;
using System.Reflection;
using System.Threading;
using System.Threading.Tasks;
using ChromaBroadcast;
using ChromaControl.Abstractions;
using Microsoft.Extensions.Hosting;
using Microsoft.Extensions.Logging;

namespace ChromaControl.Hosting
{
    /// <summary>
    /// A Chroma Control module service
    /// </summary>
    public class ModuleService : BackgroundService
    {
        /// <summary>
        /// The logger
        /// </summary>
        private readonly ILogger<ModuleService> _logger;

        /// <summary>
        /// The device provider
        /// </summary>
        private readonly IDeviceProvider _deviceProvider;

        /// <summary>
        /// Creates the module service
        /// </summary>
        /// <param name="logger">The logger</param>
        /// <param name="deviceProvider">The device provider</param>
        public ModuleService(ILogger<ModuleService> logger, IDeviceProvider deviceProvider)
        {
            _logger = logger;
            _deviceProvider = deviceProvider;
        }

        /// <summary>
        /// Executes the module service
        /// </summary>
        /// <param name="stoppingToken">The stopping token</param>
        /// <returns>A task</returns>
        protected override async Task ExecuteAsync(CancellationToken stoppingToken)
        {
            await Task.Delay(1, stoppingToken);

            if (_deviceProvider == null)
            {
                _logger.LogError("No Device Provider Set, Cannot Initialize!!!");
                return;
            }

            var version = Assembly.GetEntryAssembly().GetName().Version.ToString().Substring(0, 5);

            _logger.LogInformation($"Initializing Chroma Control - {_deviceProvider.Name} v{version}...");
            _logger.LogInformation("Initializing Device Provider...");

            _deviceProvider.Initialize();
            _deviceProvider.RequestControl();

            foreach (var device in _deviceProvider.Devices)
            {
                _logger.LogInformation($"Found Device: {device.Name} - {device.Lights.Count()} Lights");
            }

            _logger.LogInformation("Initializing Razer Chroma Broadcast SDK...");

            RzChromaBroadcastAPI.Init(_deviceProvider.GetGuid());

            RzChromaBroadcastAPI.RegisterEventNotification(OnChromaBroadcastEvent);

            _logger.LogInformation($"Chroma Control - {_deviceProvider.Name} Started Succesfully!");

            while (!stoppingToken.IsCancellationRequested)
            {
                await Task.Delay(1000, stoppingToken);
            }

            RzChromaBroadcastAPI.UnRegisterEventNotification();
            RzChromaBroadcastAPI.UnInit();
        }

        /// <summary>
        /// Occurs when a callback is recieved from the Chroma Broadcast API
        /// </summary>
        /// <param name="type">The callback type</param>
        /// <param name="status">Status data</param>
        /// <param name="effect">Effect data</param>
        /// <returns>A razer result</returns>
        private RzResult OnChromaBroadcastEvent(RzChromaBroadcastType type, RzChromaBroadcastStatus? status, RzChromaBroadcastEffect? effect)
        {
            if (type == RzChromaBroadcastType.BroadcastEffect && effect.HasValue)
            {
                var e = effect.Value;
                var c0 = e.ChromaLink1;
                var c1 = e.ChromaLink2;
                var c2 = e.ChromaLink3;
                var c3 = e.ChromaLink4;
                var c4 = e.ChromaLink5;

                foreach (var device in _deviceProvider.Devices)
                {
                    var count = device.NumberOfLights;
                    if (count <= 0)
                        continue;

                    var index = 0;
                    foreach (var light in device.Lights)
                    {
                        light.Color = Interpolate5(c0, c1, c2, c3, c4, index, count);
                        index++;
                    }

                    device.ApplyLights();
                }
            }
            else if (type == RzChromaBroadcastType.BroadcastStatus)
            {
                if (status == RzChromaBroadcastStatus.Live)
                    _logger.LogInformation("Razer Chroma Broadcast API Connected");
                else if (status == RzChromaBroadcastStatus.NotLive)
                    _logger.LogInformation("Razer Chroma Broadcast API Disconnected");
            }

            return RzResult.Success;
        }

        private static Color Interpolate5(Color c0, Color c1, Color c2, Color c3, Color c4, int index, int count)
        {
            if (count <= 1)
                return c0;

            var scaled = (index * 1024) / (count - 1);
            var seg = scaled >> 8;
            var frac = scaled & 255;

            if (seg >= 4)
            {
                seg = 3;
                frac = 256;
            }

            Color a;
            Color b;

            switch (seg)
            {
                case 0: a = c0; b = c1; break;
                case 1: a = c1; b = c2; break;
                case 2: a = c2; b = c3; break;
                default: a = c3; b = c4; break;
            }

            var inv = 256 - frac;
            var r = (a.R * inv + b.R * frac + 128) >> 8;
            var g = (a.G * inv + b.G * frac + 128) >> 8;
            var bl = (a.B * inv + b.B * frac + 128) >> 8;

            return Color.FromArgb(r, g, bl);
        }
    }
}
