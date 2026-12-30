<!--
  Copyright (C) 2026 Nethesis S.r.l.
  SPDX-License-Identifier: GPL-3.0-or-later
-->
<template>
  <cv-grid fullWidth>
    <cv-row>
      <cv-column class="page-title">
        <h2>{{ $t("status.title") }}</h2>
      </cv-column>
    </cv-row>
    <cv-row v-if="error.getStatus">
      <cv-column>
        <NsInlineNotification
          kind="error"
          :title="$t('action.get-status')"
          :description="error.getStatus"
          :showCloseButton="false"
        />
      </cv-column>
    </cv-row>
    <cv-row v-if="error.getVpnStatus">
      <cv-column>
        <NsInlineNotification
          kind="error"
          :title="$t('action.get-vpn-status')"
          :description="error.getVpnStatus"
          :showCloseButton="false"
        />
      </cv-column>
    </cv-row>
    <cv-row v-if="isCaNearExpiry">
      <cv-column>
        <NsInlineNotification
          kind="warning"
          :title="$t('status.ca_expiry_title')"
          :description="$t('status.ca_expiry_description', { date: caExpiry })"
          :showCloseButton="false"
        />
      </cv-column>
    </cv-row>
    <cv-row>
      <cv-column>
        <div
          class="card-grid grid-cols-1 md:grid-cols-2 xl:grid-cols-3 3xl:grid-cols-4"
        >
          <NsInfoCard
            light
            :title="vpnTitle"
            :description="vpnDescription"
            :icon="Network_232"
            :loading="loading.getConfiguration || loading.getVpnStatus"
            :isErrorShown="!!error.getConfiguration"
            :errorTitle="$t('error.cannot_retrieve_configuration')"
            :errorDescription="error.getConfiguration"
            class="min-height-card"
          >
            <template slot="content">
              <div class="card-rows">
                <div
                  v-if="config.mode === 'spoke' && config.hub"
                  class="card-row"
                >
                  <cv-link @click="goToAppPage(config.hub, 'accounts')">
                    {{ $t("status.users_on_hub", { hub: config.hub }) }}
                  </cv-link>
                </div>
                <div v-if="vpnAddress" class="card-row">
                  {{ $t("status.vpn_address", { ip: vpnAddress }) }}
                </div>
                <div v-if="config.configured" class="card-row mg-top-sm">
                  <NsTag
                    v-if="vpnLoaded"
                    :label="
                      vpn.running ? $t('status.running') : $t('status.stopped')
                    "
                    :kind="vpn.running ? 'green' : 'red'"
                  />
                </div>
                <NsButton
                  v-else
                  kind="ghost"
                  :icon="ArrowRight20"
                  @click="goToAppPage(instanceName, 'settings')"
                  >{{ $t("status.configure") }}</NsButton
                >
              </div>
            </template>
          </NsInfoCard>
          <NsInfoCard
            v-if="config.configured && config.mode !== 'spoke'"
            light
            :title="String(vpn.sessions.length)"
            :description="$tc('status.connected_clients', vpn.sessions.length)"
            :icon="UserMultiple32"
            :loading="loading.getVpnStatus"
            class="min-height-card"
          >
            <template slot="content">
              <div class="card-rows">
                <div class="card-row">
                  <NsButton
                    kind="ghost"
                    :icon="ArrowRight20"
                    @click="goToAppPage(instanceName, 'sessions')"
                    >{{ $t("status.go_to_sessions") }}</NsButton
                  >
                </div>
              </div>
            </template>
          </NsInfoCard>
          <NsInfoCard
            light
            :title="status.instance || '-'"
            :description="$t('status.app_instance')"
            :icon="Application32"
            :loading="loading.getStatus"
            class="min-height-card"
          >
            <template slot="content">
              <div class="card-rows">
                <div class="card-row">
                  <NsButton
                    kind="ghost"
                    :icon="Restart20"
                    :disabled="loading.getStatus || !status.node"
                    @click="isShownRestartModuleModal = true"
                  >
                    {{ core.$t("apps_status.restart_application") }}
                  </NsButton>
                </div>
              </div>
            </template>
          </NsInfoCard>
          <NsInfoCard
            light
            :title="installationNodeTitle"
            :titleTooltip="installationNodeTitleTooltip"
            :description="$t('status.installation_node')"
            :icon="Chip32"
            :loading="loading.getStatus"
            class="min-height-card"
          >
            <template slot="content">
              <div class="card-rows">
                <div class="card-row">
                  <NsButton
                    kind="ghost"
                    :icon="ArrowRight20"
                    :disabled="loading.getStatus || !status.node"
                    @click="goToNodeDetails"
                  >
                    {{ core.$t("apps_status.go_to_node_details") }}
                  </NsButton>
                </div>
              </div>
            </template>
          </NsInfoCard>
        </div>
      </cv-column>
    </cv-row>
    <!-- services -->
    <cv-row>
      <cv-column class="page-subtitle">
        <h4>{{ $t("status.failed_services") }}</h4>
      </cv-column>
    </cv-row>
    <cv-row v-if="!loading.getStatus">
      <cv-column v-if="!status.services.length">
        <cv-tile light>
          <NsEmptyState :title="$t('status.no_services')" />
        </cv-tile>
      </cv-column>
      <cv-column v-else-if="!failedServices.length">
        <cv-tile light>
          <NsEmptyState :title="$t('status.all_services_running')">
            <template #pictogram>
              <CircleCheckPictogram />
            </template>
          </NsEmptyState>
        </cv-tile>
      </cv-column>
      <cv-column v-else>
        <div
          class="card-grid grid-cols-1 md:grid-cols-2 xl:grid-cols-3 3xl:grid-cols-4"
        >
          <NsSystemdServiceCard
            v-for="service in failedServices"
            :key="service.name"
            light
            class="min-height-card"
            :serviceName="service.name"
            :active="service.active"
            :failed="service.failed"
            :enabled="service.enabled"
            :icon="Cube32"
          />
        </div>
      </cv-column>
    </cv-row>
    <cv-row v-else>
      <cv-column :md="4" :max="4">
        <cv-tile light>
          <cv-skeleton-text :paragraph="true" :line-count="4" />
        </cv-tile>
      </cv-column>
    </cv-row>
    <!-- images -->
    <cv-row>
      <cv-column class="page-subtitle">
        <h4>{{ $tc("status.app_images", 2) }}</h4>
      </cv-column>
    </cv-row>
    <cv-row>
      <cv-column>
        <cv-tile light>
          <NsDataTable
            :allRows="status.images"
            :columns="imageI18nColumns"
            :rawColumns="imageColumns"
            :sortable="true"
            :pageSizes="[10, 25, 50, 100]"
            :isLoading="loading.getStatus"
            :skeletonRows="3"
            :itemsPerPageLabel="core.$t('pagination.items_per_page')"
            :rangeOfTotalItemsLabel="core.$t('pagination.range_of_total_items')"
            :ofTotalPagesLabel="core.$t('pagination.of_total_pages')"
            :backwardText="core.$t('pagination.previous_page')"
            :forwardText="core.$t('pagination.next_page')"
            :pageNumberLabel="core.$t('pagination.page_number')"
            @updatePage="imageTablePage = $event"
          >
            <template slot="empty-state">
              <NsEmptyState :title="$t('status.no_images')" />
            </template>
            <template slot="data">
              <cv-data-table-row
                v-for="row in imageTablePage"
                :key="row.name"
                :value="row.name"
              >
                <cv-data-table-cell class="break-word">{{
                  row.name
                }}</cv-data-table-cell>
                <cv-data-table-cell>{{
                  row.size
                }}</cv-data-table-cell>
                <cv-data-table-cell>{{
                  row.created
                }}</cv-data-table-cell>
              </cv-data-table-row>
            </template>
          </NsDataTable>
        </cv-tile>
      </cv-column>
    </cv-row>
    <!-- volumes -->
    <cv-row>
      <cv-column class="page-subtitle">
        <h4>{{ $tc("status.app_volumes", 2) }}</h4>
      </cv-column>
    </cv-row>
    <cv-row>
      <cv-column>
        <cv-tile light>
          <NsDataTable
            :allRows="status.volumes"
            :columns="volumeI18nColumns"
            :rawColumns="volumeColumns"
            :sortable="true"
            :pageSizes="[10, 25, 50, 100]"
            :isLoading="loading.getStatus"
            :skeletonRows="3"
            :itemsPerPageLabel="core.$t('pagination.items_per_page')"
            :rangeOfTotalItemsLabel="core.$t('pagination.range_of_total_items')"
            :ofTotalPagesLabel="core.$t('pagination.of_total_pages')"
            :backwardText="core.$t('pagination.previous_page')"
            :forwardText="core.$t('pagination.next_page')"
            :pageNumberLabel="core.$t('pagination.page_number')"
            @updatePage="volumeTablePage = $event"
          >
            <template slot="empty-state">
              <NsEmptyState :title="$t('status.no_volumes')" />
            </template>
            <template slot="data">
              <cv-data-table-row
                v-for="row in volumeTablePage"
                :key="row.name"
                :value="row.name"
              >
                <cv-data-table-cell class="break-word">{{
                  row.name
                }}</cv-data-table-cell>
                <cv-data-table-cell class="break-word">{{
                  row.mount
                }}</cv-data-table-cell>
                <cv-data-table-cell>{{
                  row.created
                }}</cv-data-table-cell>
              </cv-data-table-row>
            </template>
          </NsDataTable>
        </cv-tile>
      </cv-column>
    </cv-row>
    <RestartModuleModal
      :visible="isShownRestartModuleModal"
      :node="status.node"
      @hide="isShownRestartModuleModal = false"
      @restarted="reloadStatus"
    />
  </cv-grid>
</template>

<script>
import moduleTask from "@/mixins/moduleTask";
import { mapState } from "vuex";
import RestartModuleModal from "@/components/RestartModuleModal.vue";
import Restart20 from "@carbon/icons-vue/es/restart/20";
import Network_232 from "@carbon/icons-vue/es/network--2/32";
import UserMultiple32 from "@carbon/icons-vue/es/user--multiple/32";
import {
  QueryParamService,
  TaskService,
  IconService,
  UtilService,
  PageTitleService,
} from "@nethserver/ns8-ui-lib";

// Services that must run once configured, for each mode
const LONG_RUNNING_SERVICES = {
  hub: [
    "openvpn-hub",
    "openvpn-hub-server",
    "openvpn-hub-dns",
    "openvpn-s2s",
    "openvpn-spoke",
  ],
  spoke: ["openvpn-spoke"],
};
const CA_WARNING_DAYS = 90;

export default {
  name: "Status",
  components: { RestartModuleModal },
  mixins: [
    moduleTask,
    TaskService,
    QueryParamService,
    IconService,
    UtilService,
    PageTitleService,
  ],
  pageTitle() {
    return this.$t("status.title") + " - " + this.appName;
  },
  data() {
    return {
      q: {
        page: "status",
      },
      urlCheckInterval: null,
      Restart20,
      Network_232,
      UserMultiple32,
      config: { configured: false, host: "", port: 0, mode: "hub" },
      vpn: { running: false, sessions: [], ca_expiry: "" },
      status: { instance: "", services: [], images: [], volumes: [] },
      imageColumns: ["name", "size", "created"],
      volumeColumns: ["name", "mount", "created"],
      imageTablePage: [],
      volumeTablePage: [],
      // Hide the server state until the first answer: a default "stopped" would mislead
      vpnLoaded: false,
      isShownRestartModuleModal: false,
      isRestarted: false,
      loading: {
        getStatus: false,
        getConfiguration: false,
        getVpnStatus: false,
      },
      error: {
        getStatus: "",
        getConfiguration: "",
        getVpnStatus: "",
      },
    };
  },
  computed: {
    ...mapState(["instanceName", "core", "appName"]),
    imageI18nColumns() {
      return this.imageColumns.map((column) => this.$t("status." + column));
    },
    volumeI18nColumns() {
      return this.volumeColumns.map((column) => this.$t("status." + column));
    },
    vpnTitle() {
      if (!this.config.configured) {
        return this.$t("status.not_configured");
      }
      return this.config.mode === "spoke" ? this.config.hub : this.config.host;
    },
    vpnAddress() {
      // Address of this node for the VPN users: through the spoke of the hub node
      if (!this.config.configured || this.config.mode === "spoke") {
        return "";
      }
      return (this.config.spoke_ip || "").split("/")[0];
    },
    vpnDescription() {
      if (!this.config.configured) {
        return this.$t("status.vpn_server");
      }
      if (this.config.mode === "spoke") {
        return this.$t("status.spoke_of_hub", { ip: this.config.spoke_ip });
      }
      return this.$t("status.hub_server_port", { port: this.config.port });
    },
    longRunningServices() {
      return LONG_RUNNING_SERVICES[this.config.mode] || [];
    },
    caExpiry() {
      const date = new Date(this.vpn.ca_expiry);
      return isNaN(date.getTime()) ? "" : date.toLocaleDateString();
    },
    isCaNearExpiry() {
      const date = new Date(this.vpn.ca_expiry);
      if (isNaN(date.getTime())) {
        return false;
      }
      return date - Date.now() < CA_WARNING_DAYS * 24 * 3600 * 1000;
    },
    failedServices() {
      // A stopped server is not "failed" for systemd, but it must run once configured
      // right after a restart the services are still starting, so only failures count
      return (this.status.services || []).filter(
        (service) =>
          service.failed ||
          (this.config.configured &&
            !this.isRestarted &&
            this.longRunningServices.includes(service.name) &&
            !service.active)
      );
    },
    installationNodeTitle() {
      if (this.status && this.status.node) {
        return this.status.node_ui_name
          ? this.status.node_ui_name
          : this.$t("status.node") + " " + this.status.node;
      }
      return "-";
    },
    installationNodeTitleTooltip() {
      return this.status && this.status.node_ui_name
        ? this.$t("status.node") + " " + this.status.node
        : "";
    },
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
  created() {
    this.getStatus();
    this.getConfiguration();
  },
  methods: {
    reloadStatus() {
      this.isRestarted = true;
      this.getStatus();
      if (this.config.configured) {
        this.getVpnStatus();
      }
    },
    byteFormat(value) {
      return this.$options.filters.byteFormat(value);
    },
    formatTimestamp(seconds) {
      return seconds ? new Date(seconds * 1000).toLocaleString() : "-";
    },
    goToNodeDetails() {
      if (this.status && this.status.node) {
        this.core.$router.push(`/nodes/${this.status.node}`);
      }
    },
    getConfiguration() {
      this.loading.getConfiguration = true;
      this.error.getConfiguration = "";
      const fail = (message) => {
        this.error.getConfiguration = message;
        this.loading.getConfiguration = false;
      };
      this.runModuleTask({
        action: "get-configuration",
        completed: (output) => {
          this.config = output;
          this.loading.getConfiguration = false;
          if (output.configured) {
            this.getVpnStatus();
          }
        },
        aborted: fail,
        failed: fail,
      });
    },
    getVpnStatus() {
      this.loading.getVpnStatus = true;
      this.error.getVpnStatus = "";
      const fail = (message) => {
        this.error.getVpnStatus = message;
        this.loading.getVpnStatus = false;
      };
      this.runModuleTask({
        action: "get-vpn-status",
        completed: (output) => {
          this.vpn = output;
          this.vpnLoaded = true;
          this.loading.getVpnStatus = false;
        },
        aborted: fail,
        failed: fail,
      });
    },
    getStatus() {
      this.loading.getStatus = true;
      this.error.getStatus = "";
      const fail = (message) => {
        this.error.getStatus = message;
        this.loading.getStatus = false;
      };
      this.runModuleTask({
        action: "get-status",
        completed: (output) => {
          this.status = output;
          this.loading.getStatus = false;
        },
        aborted: fail,
        failed: fail,
      });
    },
  },
};
</script>

<style scoped lang="scss">
@import "../styles/carbon-utils";

.break-word {
  word-break: break-word;
}

// The tag is a block of its own: text-align alone leaves it on the left
.card-row {
  display: flex;
  flex-wrap: wrap;
  justify-content: center;
  text-align: center;
}
</style>
