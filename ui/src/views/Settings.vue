<!--
  Copyright (C) 2026 Nethesis S.r.l.
  SPDX-License-Identifier: GPL-3.0-or-later
-->
<template>
  <cv-grid fullWidth>
    <cv-row>
      <cv-column class="page-title">
        <h2>{{ $t("settings.title") }}</h2>
      </cv-column>
    </cv-row>
    <cv-row v-if="error.getConfiguration">
      <cv-column>
        <NsInlineNotification
          kind="error"
          :title="$t('action.get-configuration')"
          :description="error.getConfiguration"
          :showCloseButton="false"
        />
      </cv-column>
    </cv-row>
    <cv-row>
      <cv-column>
        <cv-form
          @submit.prevent="configureModule"
          @mousedown.capture="markPointerPress"
          @focusin="keepFocusClear"
          :class="['settings-form', { 'save-failed': error.configureModule }]"
        >
          <cv-tile v-if="configured" light class="allowlist-tile">
            <cv-grid full-width class="no-padding">
              <cv-row>
                <cv-column :lg="8" class="snippet-column">
                  <NsInlineNotification
                    kind="info"
                    :title="$t('settings.restrict_apps_title')"
                    :description="$t('settings.restrict_apps_description')"
                    :actionLabel="$t('settings.go_to_http_routes')"
                    @action="goToHttpRoutes"
                    :showCloseButton="false"
                    class="mg-bottom-xs"
                  />
                  <cv-code-snippet
                    kind="oneline"
                    :feedback-aria-label="core.$t('common.copy_to_clipboard')"
                    :copy-feedback="core.$t('common.copied_to_clipboard')"
                    class="mg-bottom-sm"
                    >{{ ipAllowlist }}</cv-code-snippet
                  >
                </cv-column>
                <cv-column
                  v-if="clusterAdminUrl || savedMode === 'hub'"
                  :lg="8"
                  class="snippet-column"
                >
                  <NsInlineNotification
                    kind="warning"
                    :title="$t('settings.cluster_admin_title')"
                    :description="
                      clusterAdminUrl
                        ? $t('settings.cluster_admin_through_vpn')
                        : leaderLinkDown && leaderLinkChecksLeft
                        ? $t('settings.cluster_admin_leader_link_starting')
                        : leaderLinkDown
                        ? $t('settings.cluster_admin_leader_link_down')
                        : $t('settings.cluster_admin_leader_not_joined')
                    "
                    :showCloseButton="false"
                    class="mg-bottom-xs"
                  />
                  <cv-code-snippet
                    v-if="clusterAdminUrl"
                    kind="oneline"
                    :feedback-aria-label="core.$t('common.copy_to_clipboard')"
                    :copy-feedback="core.$t('common.copied_to_clipboard')"
                    class="mg-bottom-sm"
                    >{{ clusterAdminUrl }}</cv-code-snippet
                  >
                </cv-column>
              </cv-row>
            </cv-grid>
          </cv-tile>
          <cv-tile light class="settings-section">
            <div class="section-intro">
              <h3>{{ $t("settings.mode") }}</h3>
            </div>
            <div class="section-body">
              <NsInlineNotification
                v-if="!configured && !loading.getConfiguration"
                kind="info"
                :title="$t('settings.first_configuration_title')"
                :description="$t('settings.first_configuration_description')"
                :showCloseButton="false"
                class="maxwidth"
              />
              <cv-radio-group vertical class="mg-bottom-sm">
                <cv-radio-button
                  v-model="mode"
                  value="hub"
                  :label="$t('settings.mode_hub')"
                  :disabled="stillLoading"
                />
                <cv-radio-button
                  v-model="mode"
                  value="spoke"
                  :label="$t('settings.mode_spoke')"
                  :disabled="stillLoading || hasAccounts"
                />
              </cv-radio-group>
              <p class="bx--form__helper-text mg-bottom maxwidth">
                {{ $t("settings.mode_" + mode + "_helper") }}
              </p>
              <template v-if="mode === 'spoke'">
                <!-- Keys keep Vue from reusing this box for the user domain, with the hub label still typed in -->
                <NsComboBox
                  key="hub"
                  v-model="hub"
                  :options="hubOptions"
                  :autoFilter="true"
                  :autoHighlight="true"
                  :title="$t('settings.hub')"
                  :label="$t('settings.choose_hub')"
                  :invalid-message="$t(error.hub)"
                  :disabled="stillLoading"
                  class="mg-bottom maxwidth"
                  ref="hub"
                />
                <NsInlineNotification
                  v-if="!hubOptions.length && !loading.getConfiguration"
                  kind="warning"
                  :title="$t('settings.no_hub_title')"
                  :description="$t('settings.no_hub_description')"
                  :showCloseButton="false"
                  class="maxwidth"
                />
              </template>
            </div>
          </cv-tile>
          <template v-if="mode !== 'spoke'">
            <cv-tile light class="settings-section">
              <div class="section-intro">
                <h3>{{ $t("settings.network_title") }}</h3>
                <p>{{ $t("settings.network_intro") }}</p>
                <p>{{ $t("settings.protocol_intro") }}</p>
              </div>
              <div class="section-body">
                <NsTextInput
                  :label="$t('settings.host')"
                  placeholder="vpn.example.org"
                  v-model.trim="host"
                  :helper-text="$t('settings.host_helper')"
                  :invalid-message="$t(error.host)"
                  :disabled="stillLoading || hasAccounts"
                  class="mg-bottom maxwidth"
                  ref="host"
                >
                  <template #tooltip>
                    {{ $t("settings.host_tooltip") }}
                  </template>
                </NsTextInput>
                <NsTextInput
                  type="number"
                  min="1024"
                  max="65535"
                  v-model.number="port"
                  :label="$t('settings.port')"
                  :invalid-message="$t(error.port)"
                  :disabled="stillLoading || hasAccounts"
                  class="mg-bottom maxwidth"
                  ref="port"
                >
                  <template #tooltip>
                    {{ $t("settings.port_tooltip") }}
                  </template>
                </NsTextInput>
                <NsTextInput
                  :label="$t('settings.network')"
                  placeholder="10.8.0.0/24"
                  v-model.trim="network"
                  :helper-text="$t('settings.network_helper')"
                  :invalid-message="$t(error.network)"
                  :disabled="stillLoading || hasAccounts"
                  class="mg-bottom maxwidth"
                  ref="network"
                >
                  <template #tooltip>
                    {{ $t("settings.network_tooltip") }}
                  </template>
                </NsTextInput>
                <NsInlineNotification
                  v-if="networkSharedWith"
                  kind="warning"
                  :title="$t('settings.network_shared_title')"
                  :description="
                    $t('settings.network_shared_description', {
                      hub: networkSharedWith,
                    })
                  "
                  :showCloseButton="false"
                  class="maxwidth"
                />
              </div>
            </cv-tile>
            <cv-tile light class="settings-section">
              <div class="section-intro">
                <h3>{{ $t("settings.security_title") }}</h3>
                <p>{{ $t("settings.security_intro") }}</p>
              </div>
              <div class="section-body">
                <label class="bx--label">{{ $t("settings.auth_mode") }}</label>
                <p
                  v-if="hasAccounts"
                  class="bx--form__helper-text mg-bottom-sm"
                >
                  {{ $t("settings.auth_mode_locked") }}
                </p>
                <cv-radio-group vertical class="mg-bottom">
                  <cv-radio-button
                    v-model="authMode"
                    value="certificate_password"
                    :label="$t('settings.auth_certificate_password')"
                    :disabled="stillLoading || hasAccounts"
                  />
                  <cv-radio-button
                    v-model="authMode"
                    value="certificate"
                    :label="$t('settings.auth_certificate')"
                    :disabled="stillLoading || hasAccounts"
                  />
                </cv-radio-group>
                <template v-if="authMode === 'certificate_password'">
                  <NsComboBox
                    key="user_domain"
                    v-model="userDomain"
                    :options="userDomainOptions"
                    :autoFilter="true"
                    :autoHighlight="true"
                    :title="$t('settings.user_domain')"
                    :label="$t('settings.choose_user_domain')"
                    :invalid-message="$t(error.user_domain)"
                    :disabled="stillLoading"
                    class="mg-bottom maxwidth"
                    ref="user_domain"
                  />
                  <NsInlineNotification
                    v-if="
                      !userDomainOptions.length && !loading.getConfiguration
                    "
                    kind="warning"
                    :title="$t('settings.no_user_domain_title')"
                    :description="$t('settings.no_user_domain_description')"
                    :showCloseButton="false"
                    class="maxwidth"
                  />
                  <NsToggle
                    value="totpRequired"
                    :label="$t('settings.totp_required')"
                    v-model="totpRequired"
                    :disabled="stillLoading"
                    class="mg-bottom"
                  >
                    <template #tooltip>
                      {{ $t("settings.totp_required_tooltip") }}
                    </template>
                    <template slot="text-left">{{
                      $t("settings.disabled")
                    }}</template>
                    <template slot="text-right">{{
                      $t("settings.enabled")
                    }}</template>
                  </NsToggle>
                </template>
                <NsToggle
                  value="requirePostQuantum"
                  :label="$t('settings.require_post_quantum')"
                  v-model="requirePostQuantum"
                  :disabled="stillLoading"
                  class="mg-bottom"
                >
                  <template #tooltip>
                    {{ $t("settings.require_post_quantum_tooltip") }}
                  </template>
                  <template slot="text-left">{{
                    $t("settings.disabled")
                  }}</template>
                  <template slot="text-right">{{
                    $t("settings.enabled")
                  }}</template>
                </NsToggle>
                <NsInlineNotification
                  v-if="requirePostQuantum"
                  kind="warning"
                  :title="$t('settings.require_post_quantum_warning_title')"
                  :description="
                    $t('settings.require_post_quantum_warning_description')
                  "
                  :showCloseButton="false"
                  class="maxwidth"
                />
              </div>
            </cv-tile>
          </template>
          <cv-tile light class="settings-section">
            <div class="section-intro">
              <h3>{{ $t("settings.reach_title") }}</h3>
              <p>{{ $t("settings.reach_helper") }}</p>
              <p v-if="mode === 'hub'">
                {{
                  $t("settings.reach_internet_intro", {
                    option: $t("settings.full_tunnel"),
                  })
                }}
              </p>
            </div>
            <div class="section-body">
              <h4 v-if="mode === 'hub'">
                {{ $t("settings.reach_node_title") }}
              </h4>
              <NsToggle
                v-if="sambaAvailable"
                value="exposeSamba"
                :label="$t('settings.expose_samba')"
                v-model="exposeSamba"
                :disabled="stillLoading"
                class="mg-bottom"
              >
                <template #tooltip>
                  {{ $t("settings.expose_samba_tooltip") }}
                </template>
                <template slot="text-left">{{
                  $t("settings.disabled")
                }}</template>
                <template slot="text-right">{{
                  $t("settings.enabled")
                }}</template>
              </NsToggle>
              <NsToggle
                value="exposeSsh"
                :label="$t('settings.expose_ssh')"
                v-model="exposeSsh"
                :disabled="stillLoading"
                class="mg-bottom-sm"
              >
                <template #tooltip>
                  {{ $t("settings.expose_ssh_tooltip") }}
                </template>
                <template slot="text-left">{{
                  $t("settings.disabled")
                }}</template>
                <template slot="text-right">{{
                  $t("settings.enabled")
                }}</template>
              </NsToggle>
              <p class="bx--form__helper-text mg-bottom maxwidth">
                {{
                  sshPorts.length
                    ? $t("settings.ssh_ports_helper", {
                        ports: sshPorts.join(", "),
                      })
                    : $t("settings.ssh_ports_unknown")
                }}
              </p>
              <template v-if="mode === 'hub'">
                <h4>{{ $t("settings.reach_hub_title") }}</h4>
                <NsToggle
                  value="fullTunnel"
                  :label="$t('settings.full_tunnel')"
                  v-model="fullTunnel"
                  :disabled="stillLoading"
                  class="mg-bottom"
                >
                  <template #tooltip>
                    {{ $t("settings.full_tunnel_tooltip") }}
                  </template>
                  <template slot="text-left">{{
                    $t("settings.disabled")
                  }}</template>
                  <template slot="text-right">{{
                    $t("settings.enabled")
                  }}</template>
                </NsToggle>
                <NsInlineNotification
                  v-if="fullTunnelChanged"
                  kind="warning"
                  :title="$t('settings.full_tunnel_change_title')"
                  :description="
                    fullTunnel
                      ? $t('settings.full_tunnel_on_description')
                      : $t('settings.full_tunnel_off_description')
                  "
                  :showCloseButton="false"
                  class="maxwidth"
                />
                <NsInlineNotification
                  v-if="exitClosed"
                  kind="error"
                  :title="$t('settings.exit_closed_title')"
                  :description="$t('settings.exit_closed_description')"
                  :showCloseButton="false"
                  class="maxwidth"
                />
                <NsInlineNotification
                  v-if="exitStillOpen"
                  kind="error"
                  :title="$t('settings.exit_still_open_title')"
                  :description="$t('settings.lan_still_open_description')"
                  :showCloseButton="false"
                  class="maxwidth"
                />
                <NsToggle
                  value="lanAccess"
                  :label="$t('settings.lan_access')"
                  v-model="lanAccess"
                  :disabled="stillLoading"
                  class="mg-bottom-sm"
                >
                  <template #tooltip>
                    {{ $t("settings.lan_access_tooltip") }}
                  </template>
                  <template slot="text-left">{{
                    $t("settings.disabled")
                  }}</template>
                  <template slot="text-right">{{
                    $t("settings.enabled")
                  }}</template>
                </NsToggle>
                <p class="bx--form__helper-text mg-bottom maxwidth">
                  {{ $t("settings.lan_access_helper") }}
                </p>
                <template v-if="lanAccess">
                  <cv-text-area
                    v-model="lanNetworks"
                    :label="$t('settings.lan_networks')"
                    :placeholder="$t('settings.lan_networks_placeholder')"
                    :helper-text="$t('settings.lan_networks_helper')"
                    :invalid-message="error.lan_networks"
                    :disabled="stillLoading"
                    rows="4"
                    :class="[
                      'maxwidth',
                      nodeNetworksToAdd.length ? 'mg-bottom-xs' : 'mg-bottom',
                    ]"
                    ref="lan_networks"
                  />
                  <template v-if="nodeNetworksToAdd.length">
                    <div>
                      <NsButton
                        v-for="nodeNetwork in nodeNetworksToAdd"
                        :key="nodeNetwork"
                        type="button"
                        kind="ghost"
                        size="small"
                        :disabled="stillLoading"
                        @click="addNodeNetwork(nodeNetwork)"
                        >{{
                          $t("settings.add_node_network", {
                            network: nodeNetwork,
                          })
                        }}</NsButton
                      >
                    </div>
                    <p class="bx--form__helper-text mg-bottom maxwidth">
                      {{ $t("settings.add_node_network_helper") }}
                    </p>
                  </template>
                </template>
                <NsInlineNotification
                  v-if="lanNetworksChanged"
                  kind="info"
                  :title="
                    requirePostQuantumChanged
                      ? $t('settings.full_tunnel_change_title')
                      : $t('settings.lan_change_title')
                  "
                  :description="
                    savedLanNetworks.length
                      ? $t('settings.lan_change_description')
                      : $t('settings.lan_opened_description')
                  "
                  :showCloseButton="false"
                  class="maxwidth"
                />
                <NsInlineNotification
                  v-if="lanTurnedOff"
                  kind="warning"
                  :title="$t('settings.lan_off_title')"
                  :description="$t('settings.lan_off_description')"
                  :showCloseButton="false"
                  class="maxwidth"
                />
                <NsInlineNotification
                  v-if="lanClosed"
                  kind="error"
                  :title="$t('settings.lan_closed_title')"
                  :description="
                    lanBlockedBy.length
                      ? $t('settings.lan_blocked_description', {
                          nodes: lanBlockedBy.join(', '),
                        })
                      : $t('settings.lan_closed_description')
                  "
                  :showCloseButton="false"
                  class="maxwidth"
                />
                <NsInlineNotification
                  v-if="lanStillOpen"
                  kind="error"
                  :title="$t('settings.lan_still_open_title')"
                  :description="$t('settings.lan_still_open_description')"
                  :showCloseButton="false"
                  class="maxwidth"
                />
              </template>
            </div>
          </cv-tile>
          <div ref="saveBar" class="save-bar">
            <NsInlineNotification
              v-if="error.configureModule"
              kind="error"
              :title="$t('action.configure-module')"
              :description="error.configureModule"
              :showCloseButton="false"
              class="save-error"
            />
            <NsButton
              kind="primary"
              :icon="Save20"
              :loading="loading.configureModule"
              :disabled="stillLoading"
              >{{ $t("settings.save") }}</NsButton
            >
          </div>
        </cv-form>
      </cv-column>
    </cv-row>
  </cv-grid>
</template>

<script>
import { mapState } from "vuex";
import {
  QueryParamService,
  UtilService,
  TaskService,
  IconService,
  PageTitleService,
} from "@nethserver/ns8-ui-lib";
import ModuleTask from "@/mixins/moduleTask";

// The link of the leader takes a few seconds to connect after a save, and the hub
// writes its status file every 10 seconds: check again for about 30 seconds.
// The exit rules load after the server restarts, so their state waits for the same checks
const LEADER_LINK_CHECKS = 10;
const LEADER_LINK_CHECK_MS = 3000;

export default {
  name: "Settings",
  mixins: [
    TaskService,
    IconService,
    UtilService,
    QueryParamService,
    PageTitleService,
    ModuleTask,
  ],
  pageTitle() {
    return this.$t("settings.title") + " - " + this.appName;
  },
  data() {
    return {
      q: {
        page: "settings",
      },
      urlCheckInterval: null,
      configured: false,
      host: "",
      port: 1194,
      network: "10.8.0.0/24",
      authMode: "certificate_password",
      userDomain: "",
      userDomains: [],
      totpRequired: false,
      exposeSamba: false,
      exposeSsh: false,
      fullTunnel: false,
      // The warning and the error follow the saved value, not the toggle being edited
      savedFullTunnel: false,
      requirePostQuantum: false,
      // The notes about a change compare with the saved value, not the switch being edited
      savedRequirePostQuantum: false,
      exitState: "unknown",
      lanAccess: false,
      // The text keeps the list saved on the hub, even when the access is off
      lanNetworks: "",
      // The networks open on the hub: empty when the access is off
      savedLanNetworks: [],
      nodeNetworks: [],
      // What the backend stored after a failed save, apart from the last good values above
      storedFullTunnel: false,
      storedLanNetworks: [],
      lastSaveFailed: false,
      lanState: "off",
      lanBlockedBy: [],
      sshPorts: [],
      sambaAvailable: false,
      ipAllowlist: "",
      clusterAdminUrl: "",
      leaderLinkDown: false,
      leaderLinkChecksLeft: 0,
      leaderLinkTimer: null,
      hasAccounts: false,
      mode: "hub",
      // The note about cluster-admin follows the saved role, not the radio being edited
      savedMode: "hub",
      hub: "",
      hubs: [],
      loading: {
        getConfiguration: false,
        configureModule: false,
      },
      error: {
        getConfiguration: "",
        configureModule: "",
        host: "",
        port: "",
        network: "",
        user_domain: "",
        totp_required: "",
        mode: "",
        hub: "",
        lan_networks: "",
      },
    };
  },
  computed: {
    ...mapState(["instanceName", "core", "appName"]),
    stillLoading() {
      return this.loading.getConfiguration || this.loading.configureModule;
    },
    // Only a running hub has sessions to drop
    fullTunnelChanged() {
      return (
        this.configured &&
        this.savedMode === "hub" &&
        this.fullTunnel !== this.savedFullTunnel
      );
    },
    // Turning the switch on or off closes every session once
    requirePostQuantumChanged() {
      return (
        this.configured &&
        this.savedMode === "hub" &&
        this.requirePostQuantum !== this.savedRequirePostQuantum
      );
    },
    exitClosed() {
      return (
        this.savedMode === "hub" &&
        this.savedFullTunnel &&
        this.exitState === "closed"
      );
    },
    lanNetworkList() {
      return this.lanNetworks
        .split("\n")
        .map((line) => line.trim())
        .filter((line) => line);
    },
    nodeNetworksToAdd() {
      return this.nodeNetworks.filter(
        (nodeNetwork) => !this.lanNetworkList.includes(nodeNetwork)
      );
    },
    // A full tunnel change closes every session, so its warning alone tells the whole story.
    // A post-quantum change closes them too but says nothing on the networks: keep the note, change its title
    // An empty text cannot be saved, so it announces nothing
    lanNetworksChanged() {
      return (
        this.configured &&
        this.savedMode === "hub" &&
        this.lanAccess &&
        this.lanNetworkList.length > 0 &&
        !this.fullTunnelChanged &&
        !this.lastSaveFailed &&
        !this.sameNetworks(this.lanNetworkList, this.savedLanNetworks)
      );
    },
    // Shown with a full tunnel change too: that warning does not say the local network closes
    lanTurnedOff() {
      return (
        this.configured &&
        this.savedMode === "hub" &&
        !this.lanAccess &&
        this.savedLanNetworks.length > 0 &&
        !this.lastSaveFailed &&
        // A LAN closed by a fault or a node has nothing to close: its error says so
        ["open", "unknown"].includes(this.lanState)
      );
    },
    lanClosed() {
      return this.savedMode === "hub" && this.lanState === "closed";
    },
    // A failed save can leave the old rules loaded: compare the state with the saved values, never with the form
    lanStillOpen() {
      return (
        !this.stillLoading &&
        this.savedMode === "hub" &&
        this.lanState === "open" &&
        (!this.storedLanNetworks.length ||
          // A turn off refused before the backend stored it leaves the stored list as it was
          (this.lastSaveFailed && !this.lanAccess) ||
          (this.lastSaveFailed &&
            !this.sameNetworks(this.storedLanNetworks, this.savedLanNetworks)))
      );
    },
    exitStillOpen() {
      return (
        !this.stillLoading &&
        this.savedMode === "hub" &&
        !this.storedFullTunnel &&
        this.exitState === "open"
      );
    },
    // Another hub whose network and link overlap this one: allowed, but the users cannot tell the two VPNs apart
    networkSharedWith() {
      const wanted = this.supernet(this.network);
      if (!wanted) {
        return "";
      }
      const other = this.hubs.find((hub) => {
        const net = this.supernet(hub.network);
        if (!net) {
          return false;
        }
        const prefix = Math.min(wanted.prefix, net.prefix);
        return (
          this.maskAddress(wanted.address, prefix) ===
          this.maskAddress(net.address, prefix)
        );
      });
      return other ? other.module_id : "";
    },
    hubOptions() {
      return this.hubs.map((hub) => {
        const node = this.$t(
          hub.leader ? "settings.hub_on_leader" : "settings.hub_on_worker",
          {
            node: hub.node_name || hub.node_id,
          }
        );
        const host = hub.host ? ` (${hub.host})` : "";
        return {
          name: hub.module_id,
          label: `${hub.module_id}${host}, ${node}`,
          value: hub.module_id,
        };
      });
    },
    userDomainOptions() {
      return this.userDomains.map((domain) => ({
        name: domain,
        label: domain,
        value: domain,
      }));
    },
  },
  watch: {
    // An old error must not come back with the text area
    lanAccess() {
      this.error.lan_networks = "";
    },
  },
  created() {
    // Not in data: nothing shows it
    this.pointerPress = false;
    this.getConfiguration();
  },
  beforeRouteEnter(to, from, next) {
    next((vm) => {
      vm.watchQueryData(vm);
      vm.urlCheckInterval = vm.initUrlBindingForApp(vm, vm.q.page);
    });
  },
  beforeRouteLeave(to, from, next) {
    clearInterval(this.urlCheckInterval);
    next();
  },
  beforeDestroy() {
    // A check still running must not schedule the next one
    this.leaderLinkChecksLeft = 0;
    clearTimeout(this.leaderLinkTimer);
  },
  methods: {
    // A hub takes its network and the one next to it: {address, prefix} of that pair, null if invalid
    supernet(cidr) {
      const match =
        /^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})\/(\d{1,2})$/.exec(
          cidr || ""
        );
      if (!match) {
        return null;
      }
      const bytes = match.slice(1, 5).map(Number);
      const prefix = Number(match[5]);
      if (bytes.some((b) => b > 255) || prefix < 1 || prefix > 32) {
        return null;
      }
      const address = bytes.reduce((acc, b) => acc * 256 + b, 0);
      return { address, prefix: prefix - 1 };
    },
    sameNetworks(a, b) {
      return [...a].sort().join("\n") === [...b].sort().join("\n");
    },
    maskAddress(address, prefix) {
      return Math.floor(address / 2 ** (32 - prefix));
    },
    addNodeNetwork(nodeNetwork) {
      const text = this.lanNetworks.replace(/\s+$/, "");
      this.lanNetworks = text ? text + "\n" + nodeNetwork : nodeNetwork;
      this.error.lan_networks = "";
      // The button is gone after the click
      this.focusElement("lan_networks");
    },
    // An older backend sends no lan_access: a saved list means the access is on
    openLanNetworks(config) {
      const list = config.lan_networks || [];
      const on =
        config.lan_access === undefined ? list.length > 0 : config.lan_access;
      return on ? list : [];
    },
    // The focus of a press comes in the same task as its mouse down. A touch tap sends the mouse down after the release
    markPointerPress() {
      this.pointerPress = true;
      setTimeout(() => {
        this.pointerPress = false;
      }, 0);
    },
    // The browser takes a field under the bar as visible and does not scroll to it.
    // A press must not scroll: the page would move before the release and the click would be lost
    keepFocusClear(event) {
      const field = event.target;
      const bar = this.$refs.saveBar;
      if (this.pointerPress || !bar || bar.contains(field)) {
        return;
      }
      if (
        field.getBoundingClientRect().bottom <= bar.getBoundingClientRect().top
      ) {
        return;
      }
      // Unlike the focus itself, this honours scroll-margin-bottom
      field.scrollIntoView({ block: "nearest" });
      // A field taller than the free space keeps its top in view
      if (field.getBoundingClientRect().top < 0) {
        field.scrollIntoView({ block: "start" });
      }
    },
    goToHttpRoutes() {
      this.core.$router.push("/settings/http-routes");
    },
    getConfiguration() {
      this.loading.getConfiguration = true;
      this.error.getConfiguration = "";
      this.runModuleTask({
        action: "get-configuration",
        completed: this.getConfigurationCompleted,
        aborted: (message) => {
          this.error.getConfiguration = message;
          this.loading.getConfiguration = false;
        },
        failed: (message) => {
          this.error.getConfiguration = message;
          this.loading.getConfiguration = false;
        },
      });
    },
    scheduleLeaderLinkCheck() {
      clearTimeout(this.leaderLinkTimer);
      if (
        !this.leaderLinkDown &&
        this.exitState !== "unknown" &&
        this.lanState !== "unknown"
      ) {
        this.leaderLinkChecksLeft = 0;
      }
      if (this.leaderLinkChecksLeft > 0) {
        this.leaderLinkTimer = setTimeout(
          this.checkLeaderLink,
          LEADER_LINK_CHECK_MS
        );
      }
    },
    checkLeaderLink() {
      const stop = () => {
        this.leaderLinkChecksLeft = 0;
      };
      this.runModuleTask({
        action: "get-configuration",
        completed: (config) => {
          this.leaderLinkChecksLeft--;
          this.clusterAdminUrl = config.cluster_admin_url || "";
          this.leaderLinkDown = config.leader_link_down || false;
          this.exitState = config.exit_state || "unknown";
          this.lanState = config.lan_state || "off";
          this.lanBlockedBy = config.lan_blocked_by || [];
          this.scheduleLeaderLinkCheck();
        },
        aborted: stop,
        failed: stop,
      });
    },
    getConfigurationCompleted(config) {
      this.configured = config.configured;
      this.host = config.host;
      this.port = config.port;
      this.network = config.network;
      this.authMode = config.auth_mode;
      this.userDomains = config.user_domains;
      // NsComboBox shows the label only if the option already exists when the value changes
      this.$nextTick(() => {
        this.userDomain = config.user_domain;
      });
      this.totpRequired = config.totp_required;
      this.sambaAvailable = config.samba_available;
      this.exposeSamba = config.expose_samba && config.samba_available;
      this.exposeSsh = config.expose_ssh;
      this.fullTunnel = config.full_tunnel || false;
      this.savedFullTunnel = this.fullTunnel;
      // An older backend, or a node of a hub, sends none: read it as off
      this.requirePostQuantum = config.require_post_quantum || false;
      this.savedRequirePostQuantum = this.requirePostQuantum;
      // An older backend sends no state: read it as not known yet
      this.exitState = config.exit_state || "unknown";
      // An older backend sends no list and no state: read them as empty and off
      this.savedLanNetworks = this.openLanNetworks(config);
      this.lanAccess = this.savedLanNetworks.length > 0;
      this.lanNetworks = (config.lan_networks || []).join("\n");
      this.nodeNetworks = config.node_networks || [];
      this.storedFullTunnel = this.savedFullTunnel;
      this.storedLanNetworks = this.savedLanNetworks;
      this.lastSaveFailed = false;
      this.lanState = config.lan_state || "off";
      this.lanBlockedBy = config.lan_blocked_by || [];
      this.sshPorts = config.ssh_ports || [];
      this.ipAllowlist = config.ip_allowlist;
      this.clusterAdminUrl = config.cluster_admin_url || "";
      this.leaderLinkDown = config.leader_link_down || false;
      this.scheduleLeaderLinkCheck();
      this.hasAccounts = config.has_accounts;
      this.mode = config.mode;
      this.savedMode = config.mode;
      this.hubs = config.hubs;
      this.$nextTick(() => {
        this.hub = config.hub;
      });
      this.loading.getConfiguration = false;
      // Focus opens the hub list over the form: only guide the first configuration
      if (!this.configured) {
        this.focusElement(this.mode === "spoke" ? "hub" : "host");
      }
    },
    validateConfigureModule() {
      this.clearErrors(this);
      let firstError = "";
      if (this.mode === "spoke") {
        if (!this.hub) {
          this.error.hub = "common.required";
          this.focusElement("hub");
          return false;
        }
        return true;
      }
      if (!this.host) {
        this.error.host = "common.required";
        firstError = firstError || "host";
      }
      if (
        !Number.isInteger(this.port) ||
        this.port < 1024 ||
        this.port > 65535
      ) {
        this.error.port = "settings.port_range";
        firstError = firstError || "port";
      }
      if (!/^\d{1,3}(\.\d{1,3}){3}\/\d{1,2}$/.test(this.network)) {
        this.error.network = "settings.invalid_network";
        firstError = firstError || "network";
      }
      if (this.authMode === "certificate_password" && !this.userDomain) {
        this.error.user_domain = "settings.user_domain_required";
        firstError = firstError || "user_domain";
      }
      if (this.lanAccess && !this.lanNetworkList.length) {
        this.error.lan_networks = this.$t("settings.lan_networks_required");
        firstError = firstError || "lan_networks";
      }
      if (firstError) {
        this.focusElement(firstError);
      }
      return !firstError;
    },
    configureModuleValidationFailed(validationErrors) {
      this.loading.configureModule = false;
      for (const validationError of validationErrors) {
        // The message names the bad entry, so it is translated here and shown as is
        if (validationError.parameter === "lan_networks") {
          this.error.lan_networks = this.$t(
            "settings." + validationError.error,
            { network: validationError.value }
          );
          continue;
        }
        this.error[validationError.parameter] =
          "settings." + validationError.error;
      }
      this.focusElement(validationErrors[0].parameter);
    },
    configureModule() {
      if (!this.validateConfigureModule()) {
        return;
      }
      this.loading.configureModule = true;
      this.error.configureModule = "";
      if (this.mode === "spoke") {
        this.joinHub();
        return;
      }
      const passwordMode = this.authMode === "certificate_password";
      this.saveConfiguration({
        mode: this.mode,
        host: this.host,
        port: this.port,
        network: this.network,
        auth_mode: this.authMode,
        user_domain: passwordMode ? this.userDomain : "",
        totp_required: passwordMode && this.totpRequired,
        expose_samba: this.exposeSamba,
        expose_ssh: this.exposeSsh,
        full_tunnel: this.fullTunnel,
        require_post_quantum: this.requirePostQuantum,
        lan_access: this.lanAccess,
        // An empty list here would erase the list kept on the hub
        ...(this.lanAccess ? { lan_networks: this.lanNetworkList } : {}),
      });
    },
    configureFailed(message) {
      this.error.configureModule = message;
      this.loading.configureModule = false;
    },
    // A failed save can leave the old rules loaded: refresh what the hub runs, keep the form as typed
    saveFailed(message) {
      this.configureFailed(message);
      this.lastSaveFailed = true;
      this.runModuleTask({
        action: "get-configuration",
        completed: (config) => {
          this.storedFullTunnel = config.full_tunnel || false;
          this.storedLanNetworks = this.openLanNetworks(config);
          this.exitState = config.exit_state || "unknown";
          this.lanState = config.lan_state || "off";
          this.lanBlockedBy = config.lan_blocked_by || [];
          // The server may still be restarting: read an unknown state again, as after a good save
          this.leaderLinkChecksLeft = LEADER_LINK_CHECKS;
          this.scheduleLeaderLinkCheck();
        },
        aborted: () => {},
        failed: () => {},
      });
    },
    joinHub() {
      // The admin carries the request of this node to the hub, then the answer back:
      // no instance gets rights on another one
      this.runModuleTask({
        action: "request-spoke-certificate",
        completed: (request) => {
          this.runModuleTask({
            instance: this.hub,
            action: "add-spoke",
            data: {
              module_id: this.instanceName,
              csr: request.csr,
            },
            completed: (join) => {
              this.saveConfiguration(
                {
                  mode: "spoke",
                  hub: this.hub,
                  expose_samba: this.exposeSamba,
                  expose_ssh: this.exposeSsh,
                  join,
                },
                this.leaveHub
              );
            },
            validationFailed: (errors) => {
              this.configureFailed(
                this.$t("settings." + errors[0].error, { hub: this.hub })
              );
            },
            aborted: this.configureFailed,
            failed: this.configureFailed,
          });
        },
        validationFailed: this.configureModuleValidationFailed,
        aborted: this.configureFailed,
        failed: this.configureFailed,
      });
    },
    leaveHub(validationErrors) {
      // The hub signed already: drop this node there so it does not list a node that never joined
      this.runModuleTask({
        instance: this.hub,
        action: "remove-spoke",
        data: { module_id: this.instanceName },
        completed: () => {},
        aborted: () => {},
        failed: () => {},
      });
      this.configureModuleValidationFailed(validationErrors);
    },
    saveConfiguration(data, validationFailed) {
      this.runModuleTask({
        action: "configure-module",
        data,
        title: this.$t("settings.configuring"),
        description: this.$t("settings.instance_configuration", {
          instance: this.instanceName,
        }),
        isNotificationHidden: false,
        completed: () => {
          this.loading.configureModule = false;
          this.leaderLinkChecksLeft = LEADER_LINK_CHECKS;
          this.getConfiguration();
        },
        validationFailed:
          validationFailed || this.configureModuleValidationFailed,
        aborted: this.saveFailed,
        failed: this.saveFailed,
      });
    },
  },
};
</script>

<style scoped lang="scss">
@import "../styles/carbon-utils";

.mg-bottom {
  margin-bottom: $spacing-06;
}

.mg-bottom-sm {
  margin-bottom: $spacing-04;
}

.mg-bottom-xs {
  margin-bottom: $spacing-03;
}

.no-padding {
  padding: 0;
  // Keeps the lines short on wide screens, close to the width of the form below
  max-width: 80rem;
  margin-left: 0;
}

// Side by side, the snippets line up under notifications of the same height
.snippet-column {
  display: flex;
  flex-direction: column;
}

.snippet-column .bx--inline-notification {
  flex-grow: 1;
  max-width: none;
  align-items: flex-start;
}

.snippet-column .bx--snippet {
  max-width: none;
}

// The title stays above the text in both notifications, whatever the width
.snippet-column ::v-deep .bx--inline-notification__text-wrapper {
  flex-direction: column;
}

.maxwidth {
  max-width: 38rem;
}

.allowlist-tile {
  margin-bottom: $spacing-07;
}

.settings-section {
  display: flex;
  flex-wrap: wrap;
  gap: $spacing-05 $spacing-09;
  margin-bottom: $spacing-07;
  padding: $spacing-07;
}

.section-intro {
  // Same width in every tile: a long title wraps instead of widening the column
  flex: 0 1 15rem;
  min-width: 0;
  overflow-wrap: break-word;
  hyphens: auto;

  h3 {
    margin-bottom: $spacing-03;
  }

  p {
    margin-bottom: $spacing-03;
    color: $text-02;
  }
}

.section-body {
  flex: 999 1 30rem;
  min-width: 0;

  h4 {
    margin-bottom: $spacing-05;
  }

  h4:not(:first-child) {
    margin-top: $spacing-07;
  }
}

// Sticky stops at its parent, so the bar is a direct child of the form
.save-bar {
  position: sticky;
  bottom: 0;
  z-index: 1;
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  justify-content: flex-end;
  gap: $spacing-05;
  padding: $spacing-05 $spacing-07;
  background-color: $ui-02;
  border-top: 1px solid $ui-03;
}

.save-bar .save-error {
  flex: 1 1 20rem;
  max-width: none;
  // The notification style has a bottom margin of its own
  margin: 0;
}

// Carbon gives a notification 18rem at least: too wide for a phone
.settings-form ::v-deep .bx--inline-notification {
  min-width: 0;
}

// Without it the browser sees a field under the bar as visible and does not scroll
.settings-form ::v-deep * {
  scroll-margin-bottom: 10rem;
}

// The bar is higher on a phone while the error shows
.settings-form.save-failed ::v-deep * {
  scroll-margin-bottom: 17rem;
}

.settings-form .save-bar ::v-deep * {
  scroll-margin-bottom: 0;
}

@media (max-width: 41.98rem) {
  .settings-section,
  .save-bar {
    padding: $spacing-05;
  }
}
</style>
