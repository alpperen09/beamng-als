angular.module('beamng.apps')
.directive('antiLagHud', [function () {
  return {
    template: `
      <div class="bngApp" style="width:100%; height:100%; box-sizing:border-box; padding:8px 10px; background:rgba(14,16,20,0.88); border:1px solid rgba(255,255,255,0.12); border-radius:8px; color:#f2f4f8; font-family:'Roboto',sans-serif; display:flex; flex-direction:column; justify-content:space-between; user-select:none; overflow:hidden;">
        <!-- Header: Title + Status Badge -->
        <div style="display:flex; align-items:center; justify-content:space-between; gap:6px;">
          <div style="display:flex; align-items:center; gap:6px;">
            <span style="display:inline-block; width:8px; height:8px; border-radius:50%;" ng-style="{'background': statusDotColor, 'box-shadow': statusGlow}"></span>
            <span style="font-size:12px; font-weight:700; letter-spacing:0.8px; color:#ffffff;">ANTI-LAG</span>
          </div>
          <div style="font-size:10px; font-weight:700; letter-spacing:0.6px; padding:2px 7px; border-radius:4px; text-transform:uppercase;"
               ng-style="{'background': badgeBg, 'color': badgeColor, 'border': '1px solid ' + badgeBorder}">
            {{ stateText }}
          </div>
        </div>

        <!-- Boost Bar + Readout -->
        <div style="margin-top:4px;">
          <div style="display:flex; justify-content:space-between; align-items:baseline; font-size:11px; margin-bottom:3px;">
            <span style="color:#9aa3b2; font-weight:600;">BOOST</span>
            <span style="font-family:monospace; font-size:12px; font-weight:700; color:#ffffff;">
              {{ boostBar | number:2 }} bar <span style="color:#8b95a5; font-weight:400;">({{ boostPSI | number:1 }} psi)</span>
            </span>
          </div>
          <div style="position:relative; height:10px; background:rgba(255,255,255,0.10); border-radius:5px; overflow:hidden;">
            <div style="height:100%; border-radius:5px; transition:width 0.06s linear;"
                 ng-style="{'width': boostPercent + '%', 'background': boostBarGradient}"></div>
            <div ng-if="targetPercent > 2"
                 style="position:absolute; top:0; bottom:0; width:2px; background:#ffffff; box-shadow:0 0 4px #fff;"
                 ng-style="{'left': targetPercent + '%'}"></div>
          </div>
        </div>

        <!-- Telemetry Row: Turbo RPM & Exhaust Temp -->
        <div style="display:flex; justify-content:space-between; gap:8px; font-size:10.5px; color:#b6bfce; margin-top:2px;">
          <div>
            <span style="color:#7f8a9c;">TURBO:</span>
            <span style="font-family:monospace; font-weight:700; color:#e6ecf5;">{{ turboRpmK }}k</span>
          </div>
          <div>
            <span style="color:#7f8a9c;">EGT:</span>
            <span style="font-family:monospace; font-weight:700;" ng-style="{'color': egtColor}">{{ exhaustTemp | number:0 }}°C</span>
          </div>
          <div>
            <span style="color:#7f8a9c;">2-STEP:</span>
            <span style="font-family:monospace; font-weight:700;" ng-style="{'color': data.launchEnabled ? '#ffb020' : '#7f8a9c'}">{{ data.launchRPM }}</span>
          </div>
        </div>

        <!-- Interactive Control Buttons -->
        <div style="display:flex; gap:4px; margin-top:4px;">
          <button type="button" ng-click="toggleAls()"
                  style="flex:1.1; border:none; border-radius:4px; padding:4px 0; font-size:10px; font-weight:700; cursor:pointer; color:#fff;"
                  ng-style="{'background': data.isEnabled ? '#e64a19' : '#2c3340'}">
            {{ data.isEnabled ? 'ALS ON' : 'ALS OFF' }} [Y]
          </button>
          <button type="button" ng-click="cycleMode()"
                  style="flex:1.15; border:none; border-radius:4px; padding:4px 0; font-size:10px; font-weight:700; cursor:pointer; color:#fff;"
                  ng-style="{'background': modeBtnBg}">
            {{ modeLabel }} [S+Y]
          </button>
          <button type="button" ng-click="toggleLaunch()"
                  style="flex:1.05; border:none; border-radius:4px; padding:4px 0; font-size:10px; font-weight:700; cursor:pointer; color:#fff;"
                  ng-style="{'background': data.launchEnabled ? '#d97706' : '#2c3340'}">
            2-STEP [S+U]
          </button>
        </div>

        <!-- RPM Adjust & Rolling Hint Footer -->
        <div style="display:flex; align-items:center; justify-content:space-between; font-size:9.5px; color:#8691a4; margin-top:2px;">
          <span>HOLD <b style="color:#d6deeb;">[U]</b> ROLLING ALS</span>
          <div style="display:flex; align-items:center; gap:3px;">
            <button type="button" ng-click="changeRpm(-250)" style="background:#262d38; color:#e0e6f0; border:none; border-radius:3px; padding:1px 6px; font-size:10px; font-weight:700; cursor:pointer;" title="Alt+J">-</button>
            <span style="font-size:9px; color:#9aa3b2;">ALT+J/K</span>
            <button type="button" ng-click="changeRpm(250)" style="background:#262d38; color:#e0e6f0; border:none; border-radius:3px; padding:1px 6px; font-size:10px; font-weight:700; cursor:pointer;" title="Alt+K">+</button>
          </div>
        </div>
      </div>
    `,
    replace: true,
    restrict: 'EA',
    scope: true,
    link: function (scope) {
      scope.data = {
        hasTurbo: false,
        isEnabled: false,
        mode: 'off',
        modeLabel: 'OFF',
        selectedMode: 'sport',
        state: 'off',
        launchEnabled: false,
        launchRPM: 4000,
        boostPSI: 0,
        maxBoostPSI: 15,
        targetBoostPSI: 0,
        turboRPM: 0,
        exhaustTemp: 80,
        antilagCoef: 0
      }

      function refreshView() {
        var d = scope.data
        var maxPsi = Math.max(d.maxBoostPSI || 15, 5)
        var psi = Math.max(d.boostPSI || 0, 0)
        scope.boostPSI = psi
        scope.boostBar = psi * 0.0689476
        scope.boostPercent = Math.min(Math.max((psi / maxPsi) * 100, 0), 100)
        scope.targetPercent = Math.min(Math.max(((d.targetBoostPSI || 0) / maxPsi) * 100, 0), 100)
        scope.turboRpmK = ((d.turboRPM || 0) / 1000).toFixed(0)
        scope.exhaustTemp = d.exhaustTemp || 0
        scope.modeLabel = (d.selectedMode || 'SPORT').toUpperCase()

        if (d.exhaustTemp > 700) {
          scope.egtColor = '#ff4d4d'
        } else if (d.exhaustTemp > 520) {
          scope.egtColor = '#ffab2e'
        } else {
          scope.egtColor = '#e6ecf5'
        }

        if (d.selectedMode === 'rally') {
          scope.modeBtnBg = d.isEnabled ? '#b91c1c' : '#3a2429'
        } else if (d.selectedMode === 'sport') {
          scope.modeBtnBg = d.isEnabled ? '#d97706' : '#3a3022'
        } else {
          scope.modeBtnBg = d.isEnabled ? '#0284c7' : '#223340'
        }

        var st = d.state || 'off'
        if (st === 'active') {
          scope.stateText = 'ALS ACTIVE'
          scope.statusDotColor = '#ff5722'
          scope.statusGlow = '0 0 8px #ff5722'
          scope.badgeBg = 'rgba(255,87,34,0.22)'
          scope.badgeColor = '#ff784e'
          scope.badgeBorder = 'rgba(255,87,34,0.65)'
          scope.boostBarGradient = 'linear-gradient(90deg, #ff9800, #ff3d00)'
        } else if (st === 'launch') {
          scope.stateText = '2-STEP LAUNCH'
          scope.statusDotColor = '#ffb300'
          scope.statusGlow = '0 0 8px #ffb300'
          scope.badgeBg = 'rgba(255,179,0,0.22)'
          scope.badgeColor = '#ffd54f'
          scope.badgeBorder = 'rgba(255,179,0,0.65)'
          scope.boostBarGradient = 'linear-gradient(90deg, #ffc107, #ff5722)'
        } else if (st === 'rolling') {
          scope.stateText = 'ROLLING ALS'
          scope.statusDotColor = '#ff1744'
          scope.statusGlow = '0 0 10px #ff1744'
          scope.badgeBg = 'rgba(255,23,68,0.25)'
          scope.badgeColor = '#ff5252'
          scope.badgeBorder = 'rgba(255,23,68,0.75)'
          scope.boostBarGradient = 'linear-gradient(90deg, #ff5252, #ff1744)'
        } else if (st === 'manual') {
          scope.stateText = 'MANUAL SPOOL'
          scope.statusDotColor = '#ff6d00'
          scope.statusGlow = '0 0 8px #ff6d00'
          scope.badgeBg = 'rgba(255,109,0,0.22)'
          scope.badgeColor = '#ff9e40'
          scope.badgeBorder = 'rgba(255,109,0,0.65)'
          scope.boostBarGradient = 'linear-gradient(90deg, #ff9100, #ff3d00)'
        } else if (st === 'armed') {
          scope.stateText = 'ARMED'
          scope.statusDotColor = '#22c55e'
          scope.statusGlow = '0 0 6px #22c55e'
          scope.badgeBg = 'rgba(34,197,94,0.18)'
          scope.badgeColor = '#4ade80'
          scope.badgeBorder = 'rgba(34,197,94,0.5)'
          scope.boostBarGradient = 'linear-gradient(90deg, #0ea5e9, #22c55e)'
        } else if (st === 'standby') {
          scope.stateText = 'STANDBY'
          scope.statusDotColor = '#38bdf8'
          scope.statusGlow = 'none'
          scope.badgeBg = 'rgba(56,189,248,0.15)'
          scope.badgeColor = '#7dd3fc'
          scope.badgeBorder = 'rgba(56,189,248,0.4)'
          scope.boostBarGradient = 'linear-gradient(90deg, #0284c7, #38bdf8)'
        } else if (st === 'cooldown') {
          scope.stateText = 'COOLDOWN'
          scope.statusDotColor = '#60a5fa'
          scope.statusGlow = '0 0 6px #60a5fa'
          scope.badgeBg = 'rgba(96,165,250,0.2)'
          scope.badgeColor = '#93c5fd'
          scope.badgeBorder = 'rgba(96,165,250,0.5)'
          scope.boostBarGradient = 'linear-gradient(90deg, #3b82f6, #60a5fa)'
        } else if (st === 'noturbo') {
          scope.stateText = 'NO TURBO'
          scope.statusDotColor = '#64748b'
          scope.statusGlow = 'none'
          scope.badgeBg = 'rgba(100,116,139,0.2)'
          scope.badgeColor = '#94a3b8'
          scope.badgeBorder = 'rgba(100,116,139,0.4)'
          scope.boostBarGradient = '#475569'
        } else {
          scope.stateText = 'OFF'
          scope.statusDotColor = '#64748b'
          scope.statusGlow = 'none'
          scope.badgeBg = 'rgba(100,116,139,0.18)'
          scope.badgeColor = '#94a3b8'
          scope.badgeBorder = 'rgba(100,116,139,0.35)'
          scope.boostBarGradient = 'linear-gradient(90deg, #0284c7, #38bdf8)'
        }
      }

      scope.toggleAls = function () {
        bngApi.activeObjectLua('if extensions.antiLagSystem then extensions.antiLagSystem.toggleEnabled() end')
      }
      scope.cycleMode = function () {
        bngApi.activeObjectLua('if extensions.antiLagSystem then extensions.antiLagSystem.cycleMode() end')
      }
      scope.toggleLaunch = function () {
        bngApi.activeObjectLua('if extensions.antiLagSystem then extensions.antiLagSystem.toggleLaunchControl() end')
      }
      scope.changeRpm = function (delta) {
        bngApi.activeObjectLua('if extensions.antiLagSystem then extensions.antiLagSystem.changeLaunchRPM(' + delta + ') end')
      }

      scope.$on('AntiLagSystemState', function (event, payload) {
        scope.$evalAsync(function () {
          if (payload) {
            scope.data = payload
            refreshView()
          }
        })
      })

      scope.$on('VehicleFocusChanged', function () {
        bngApi.activeObjectLua('if extensions.antiLagSystem then extensions.antiLagSystem.requestState() end')
      })

      refreshView()
      bngApi.activeObjectLua('if extensions.antiLagSystem then extensions.antiLagSystem.requestState() end')
    }
  }
}])
