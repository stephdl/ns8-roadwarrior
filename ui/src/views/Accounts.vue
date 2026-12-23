<!--
  Copyright (C) 2026 Nethesis S.r.l.
  SPDX-License-Identifier: GPL-3.0-or-later
-->
<template>
  <cv-grid fullWidth>
    <cv-row>
      <cv-column class="page-title">
        <h2>{{ $t("accounts.title") }}</h2>
      </cv-column>
    </cv-row>
    <cv-row>
      <cv-column>
        <cv-tile light>
          <div class="toolbar">
            <NsButton
              kind="primary"
              :icon="Add20"
              :disabled="loading.listAccounts || !configured"
              @click="showAddModal"
              >{{ $t("accounts.add_account") }}</NsButton
            >
            <NsButton
              kind="secondary"
              :icon="Restart20"
              :loading="loading.listAccounts"
              :disabled="loading.listAccounts || !configured"
              @click="listAccounts"
              >{{ $t("accounts.refresh") }}</NsButton
            >
            <NsButton
              kind="tertiary"
              :icon="Download20"
              :disabled="!configured"
              @click="showDownloadAllModal"
              >{{ $t("accounts.download_all_history") }}</NsButton
            >
          </div>
          <NsDataTable
            :allRows="accountRows"
            :columns="i18nTableColumns"
            :rawColumns="tableColumns"
            :sortable="true"
            :pageSizes="[10, 25, 50, 100]"
            :overflow-menu="true"
            isSearchable
            :filterRowsCallback="searchAccounts"
            :searchPlaceholder="$t('accounts.search')"
            :searchClearLabel="core.$t('common.clear_search')"
            :noSearchResultsLabel="core.$t('common.no_search_results')"
            :noSearchResultsDescription="
              core.$t('common.no_search_results_description')
            "
            :isLoading="loading.getConfiguration || loading.listAccounts"
            :skeletonRows="3"
            :isErrorShown="!!error.listAccounts"
            :errorTitle="$t('action.list-accounts')"
            :errorDescription="error.listAccounts"
            :itemsPerPageLabel="core.$t('pagination.items_per_page')"
            :rangeOfTotalItemsLabel="core.$t('pagination.range_of_total_items')"
            :ofTotalPagesLabel="core.$t('pagination.of_total_pages')"
            :backwardText="core.$t('pagination.previous_page')"
            :forwardText="core.$t('pagination.next_page')"
            :pageNumberLabel="core.$t('pagination.page_number')"
            @updatePage="tablePage = $event"
          >
            <template slot="empty-state">
              <SpokeEmptyState v-if="hub" :hub="hub" page="accounts" />
              <NsEmptyState
                v-else-if="!configured"
                :title="$t('status.not_configured')"
              >
                <template #description>
                  <div class="mg-bottom">
                    {{ $t("accounts.not_configured_description") }}
                  </div>
                  <NsButton
                    kind="ghost"
                    :icon="ArrowRight20"
                    @click="goToAppPage(instanceName, 'settings')"
                    >{{ $t("status.configure") }}</NsButton
                  >
                </template>
              </NsEmptyState>
              <NsEmptyState v-else :title="$t('accounts.no_accounts')">
                <template #description>
                  <div class="mg-bottom">
                    {{ $t("accounts.no_accounts_description") }}
                  </div>
                  <NsButton
                    kind="primary"
                    :icon="Add20"
                    @click="showAddModal"
                    >{{ $t("accounts.add_account") }}</NsButton
                  >
                </template>
              </NsEmptyState>
            </template>
            <template slot="data">
              <cv-data-table-row
                v-for="(row, rowIndex) in tablePage"
                :key="`${rowIndex}`"
                :value="`${rowIndex}`"
              >
                <cv-data-table-cell class="break-word">{{
                  row.name
                }}</cv-data-table-cell>
                <cv-data-table-cell>
                  <NsTag
                    :label="$t('accounts.certificate_' + row.certificate)"
                    :kind="row.certificate === 'valid' ? 'green' : 'red'"
                  />
                </cv-data-table-cell>
                <cv-data-table-cell v-if="passwordMode">
                  <NsTag
                    :label="
                      row.totp_enrolled
                        ? $t('accounts.totp_enrolled')
                        : $t('accounts.totp_not_enrolled')
                    "
                    :kind="row.totp_enrolled ? 'green' : 'gray'"
                  />
                </cv-data-table-cell>
                <cv-data-table-cell>
                  <NsTag
                    v-if="row.disabled"
                    kind="high-contrast"
                    :label="$t('accounts.disabled')"
                  />
                  <!-- A failed disconnect can leave the session of a disabled account open -->
                  <NsTag
                    v-if="!row.disabled || row.connected"
                    :label="
                      row.connected
                        ? $t('accounts.connected')
                        : $t('accounts.not_connected')
                    "
                    :kind="row.connected ? 'blue' : 'gray'"
                  />
                </cv-data-table-cell>
                <cv-data-table-cell>
                  <div>{{ formatTimestamp(lastSecond(row.expires_at)) }}</div>
                  <NsTag
                    v-if="row.expired"
                    kind="red"
                    :label="$t('accounts.expired')"
                  />
                </cv-data-table-cell>
                <cv-data-table-cell v-if="showReach">{{
                  row.reach
                }}</cv-data-table-cell>
                <cv-data-table-cell>{{
                  formatTimestamp(row.last_login)
                }}</cv-data-table-cell>
                <cv-data-table-cell class="table-overflow-menu-cell">
                  <cv-overflow-menu flip-menu class="table-overflow-menu">
                    <cv-overflow-menu-item
                      :disabled="row.certificate !== 'valid'"
                      @click="downloadProfile(row)"
                    >
                      <NsMenuItem
                        :icon="Download20"
                        :label="$t('accounts.download_profile')"
                      />
                    </cv-overflow-menu-item>
                    <cv-overflow-menu-item
                      :disabled="row.certificate !== 'valid'"
                      @click="downloadProfile(row, 'zip')"
                    >
                      <NsMenuItem
                        :icon="Download20"
                        :label="$t('accounts.download_archive')"
                      />
                    </cv-overflow-menu-item>
                    <cv-overflow-menu-item @click="showHistoryModal(row)">
                      <NsMenuItem
                        :icon="RecentlyViewed20"
                        :label="$t('accounts.login_history')"
                      />
                    </cv-overflow-menu-item>
                    <NsMenuDivider />
                    <cv-overflow-menu-item @click="showEditModal(row)">
                      <NsMenuItem
                        :icon="Edit20"
                        :label="$t('accounts.edit_account')"
                      />
                    </cv-overflow-menu-item>
                    <cv-overflow-menu-item
                      v-if="passwordMode"
                      :disabled="row.disabled"
                      @click="startEnrollment(row)"
                    >
                      <NsMenuItem
                        :icon="Password20"
                        :label="
                          row.totp_enrolled
                            ? $t('accounts.replace_totp')
                            : $t('accounts.enroll_totp')
                        "
                      />
                    </cv-overflow-menu-item>
                    <!-- Red only when the user cannot log in without it -->
                    <cv-overflow-menu-item
                      v-if="passwordMode && row.totp_enrolled"
                      :disabled="row.disabled"
                      :danger="totpRequired"
                      :class="{ 'cut-off': totpRequired }"
                      @click="showResetTotpModal(row)"
                    >
                      <NsMenuItem
                        :icon="Reset20"
                        :label="$t('accounts.reset_totp')"
                      />
                    </cv-overflow-menu-item>
                    <NsMenuDivider />
                    <cv-overflow-menu-item
                      v-if="row.connected"
                      danger
                      class="cut-off"
                      @click="killSession(row)"
                    >
                      <NsMenuItem
                        :icon="Logout20"
                        :label="$t('accounts.disconnect')"
                      />
                    </cv-overflow-menu-item>
                    <cv-overflow-menu-item
                      :danger="!row.disabled"
                      :class="{ 'cut-off': !row.disabled }"
                      @click="
                        row.disabled
                          ? enableAccount(row)
                          : showDisableModal(row)
                      "
                    >
                      <NsMenuItem
                        :icon="Power20"
                        :label="
                          row.disabled
                            ? $t('accounts.enable')
                            : $t('accounts.disable')
                        "
                      />
                    </cv-overflow-menu-item>
                    <cv-overflow-menu-item
                      :disabled="row.disabled || row.certificate === 'revoked'"
                      danger
                      class="cut-off"
                      @click="showRenewModal(row)"
                    >
                      <NsMenuItem
                        :icon="Renew20"
                        :label="$t('accounts.renew')"
                      />
                    </cv-overflow-menu-item>
                    <NsMenuDivider />
                    <cv-overflow-menu-item
                      danger
                      class="cut-off"
                      @click="showRemoveModal(row)"
                    >
                      <NsMenuItem
                        :icon="TrashCan20"
                        :label="$t('accounts.remove')"
                      />
                    </cv-overflow-menu-item>
                  </cv-overflow-menu>
                </cv-data-table-cell>
              </cv-data-table-row>
            </template>
          </NsDataTable>
          <NsInlineNotification
            v-if="error.action"
            kind="error"
            :title="error.actionTitle"
            :description="error.action"
            :showCloseButton="true"
            @close="error.action = ''"
          />
        </cv-tile>
      </cv-column>
    </cv-row>
    <!-- add -->
    <NsModal
      size="default"
      :visible="isShownAddModal"
      :primary-button-disabled="loading.addAccount || !newName"
      :isLoading="loading.addAccount"
      @modal-hidden="isShownAddModal = false"
      @primary-click="addAccount"
    >
      <template slot="title">{{ $t("accounts.add_account") }}</template>
      <template slot="content">
        <cv-form @submit.prevent="addAccount" class="add-form">
          <p class="mg-bottom">
            {{
              passwordMode
                ? $t("accounts.add_description_password")
                : $t("accounts.add_description_certificate")
            }}
          </p>
          <NsComboBox
            v-if="passwordMode"
            v-model="newName"
            :options="userOptions"
            :autoFilter="true"
            :autoHighlight="true"
            :title="$t('accounts.user')"
            :label="$t('accounts.choose_user')"
            :invalid-message="$t(error.name)"
            :disabled="loading.listDomainUsers || loading.addAccount"
            ref="name"
          />
          <NsTextInput
            v-else
            v-model.trim="newName"
            :label="$t('accounts.name')"
            :helper-text="$t('accounts.name_helper')"
            :invalid-message="$t(error.name)"
            :disabled="loading.addAccount"
            ref="name"
            @keydown.enter="addAccount"
          />
          <!-- cv-date-picker has no disabled prop: the fieldset disables its input -->
          <fieldset
            class="date-fieldset"
            :disabled="loading.listDomainUsers || loading.addAccount"
          >
            <div class="date-row">
              <cv-date-picker
                kind="single"
                :cal-options="calOptions"
                :placeholder="datePlaceholder"
                :pattern="datePattern"
                :date-label="$t('accounts.last_day')"
                :invalid-message="$t(error.expires_at)"
                v-model="newLastDay"
              />
              <NsButton
                v-if="newLastDay"
                type="button"
                kind="ghost"
                size="field"
                class="no-end-date"
                @click="newLastDay = ''"
                >{{ $t("accounts.no_end_date") }}</NsButton
              >
            </div>
            <p class="bx--form__helper-text mg-bottom-sm">
              {{ $t("accounts.last_day_helper") }}
            </p>
          </fieldset>
          <div class="mg-top">
            <NsToggle
              value="newAllowInternet"
              :label="$t('accounts.allow_internet')"
              v-model="newAllowInternetShown"
              :disabled="loading.addAccount || !internetUsable"
              class="mg-bottom-sm"
            >
              <template slot="text-left">{{
                $t("settings.disabled")
              }}</template>
              <template slot="text-right">{{
                $t("settings.enabled")
              }}</template>
            </NsToggle>
            <p
              v-if="hubSettingsRead && !fullTunnel"
              class="bx--form__helper-text"
            >
              {{ $t("accounts.off_in_settings") }}
            </p>
            <p v-else class="bx--form__helper-text">
              {{ $t("accounts.allow_internet_helper") }}
            </p>
            <NsToggle
              value="newAllowLan"
              :label="$t('accounts.allow_lan')"
              v-model="newAllowLanShown"
              :disabled="loading.addAccount || !lanUsable"
              class="mg-top mg-bottom-sm"
            >
              <template slot="text-left">{{
                $t("settings.disabled")
              }}</template>
              <template slot="text-right">{{
                $t("settings.enabled")
              }}</template>
            </NsToggle>
            <p
              v-if="hubSettingsRead && !lanAccess"
              class="bx--form__helper-text"
            >
              {{ $t("accounts.off_in_settings") }}
            </p>
            <p v-else class="bx--form__helper-text">
              {{ $t("accounts.allow_lan_helper") }}
            </p>
          </div>
          <NsInlineNotification
            v-if="error.addAccount"
            kind="error"
            :title="$t('action.add-account')"
            :description="error.addAccount"
            :showCloseButton="false"
          />
        </cv-form>
      </template>
      <template slot="secondary-button">{{
        core.$t("common.cancel")
      }}</template>
      <template slot="primary-button">{{ $t("accounts.add") }}</template>
    </NsModal>
    <!-- TOTP enrollment: the secret is shown once -->
    <NsModal
      size="default"
      :visible="isShownTotpModal"
      :primary-button-disabled="
        !enrollment || loading.confirmTotp || !/^\d{6}$/.test(totpCode)
      "
      :isLoading="loading.confirmTotp"
      @modal-hidden="hideTotpModal"
      @primary-click="confirmTotp"
    >
      <template slot="title">{{
        $t("accounts.enroll_totp_title", { name: totpAccount })
      }}</template>
      <template slot="content">
        <cv-skeleton-text
          v-if="loading.enrollTotp"
          :paragraph="true"
          :line-count="5"
        />
        <NsInlineNotification
          v-if="error.enrollTotp"
          kind="error"
          :title="$t('action.enroll-totp')"
          :description="error.enrollTotp"
          :showCloseButton="false"
        />
        <template v-if="enrollment">
          <NsInlineNotification
            kind="warning"
            :title="$t('accounts.totp_once_title')"
            :description="$t('accounts.totp_once_description')"
            :showCloseButton="false"
          />
          <p class="mg-bottom">{{ $t("accounts.totp_scan") }}</p>
          <div class="qr mg-bottom">
            <img :src="qrDataUrl" :alt="$t('accounts.qr_alt')" />
          </div>
          <p class="mg-bottom-sm">{{ $t("accounts.totp_manual") }}</p>
          <NsCodeSnippet
            :copyTooltip="core.$t('common.copy_to_clipboard')"
            :copy-feedback="core.$t('common.copied_to_clipboard')"
            :feedback-aria-label="core.$t('common.copied_to_clipboard')"
            :wrap-text="true"
            hideExpandButton
            class="mg-bottom"
            >{{ enrollment.secret }}</NsCodeSnippet
          >
          <cv-form @submit.prevent="confirmTotp">
            <NsTextInput
              v-model.trim="totpCode"
              :label="$t('accounts.totp_code')"
              :helper-text="$t('accounts.totp_code_helper')"
              :invalid-message="$t(error.code)"
              :disabled="loading.confirmTotp"
              maxlength="6"
              ref="code"
            />
          </cv-form>
          <NsInlineNotification
            v-if="error.confirmTotp"
            kind="error"
            :title="$t('action.confirm-totp')"
            :description="error.confirmTotp"
            :showCloseButton="false"
          />
        </template>
      </template>
      <template slot="secondary-button">{{
        core.$t("common.cancel")
      }}</template>
      <template slot="primary-button">{{ $t("accounts.activate") }}</template>
    </NsModal>
    <!-- reset TOTP -->
    <NsModal
      size="default"
      kind="danger"
      :visible="isShownResetTotpModal"
      :isLoading="loading.resetTotp"
      :primary-button-disabled="loading.resetTotp"
      @modal-hidden="isShownResetTotpModal = false"
      @primary-click="resetTotp"
    >
      <template slot="title">{{ $t("accounts.reset_totp") }}</template>
      <template slot="content">
        <p>
          {{
            $t(
              totpRequired
                ? "accounts.reset_totp_description_required"
                : "accounts.reset_totp_description",
              { name: currentAccount }
            )
          }}
        </p>
      </template>
      <template slot="secondary-button">{{
        core.$t("common.cancel")
      }}</template>
      <template slot="primary-button">{{ $t("accounts.reset") }}</template>
    </NsModal>
    <!-- end date and permissions -->
    <NsModal
      size="default"
      :visible="isShownEditModal"
      :primary-button-disabled="editSaving || !editSavable"
      :isLoading="editSaving"
      @modal-hidden="isShownEditModal = false"
      @primary-click="saveAccount"
    >
      <template slot="title">{{
        $t("accounts.edit_title", { name: currentAccount })
      }}</template>
      <template slot="content">
        <cv-form @submit.prevent="saveAccount">
          <p class="mg-bottom">{{ $t("accounts.edit_description") }}</p>
          <fieldset class="date-fieldset" :disabled="editSaving">
            <div class="date-row">
              <cv-date-picker
                kind="single"
                :cal-options="calOptions"
                :placeholder="datePlaceholder"
                :pattern="datePattern"
                :date-label="$t('accounts.last_day')"
                :invalid-message="$t(error.expires_at)"
                v-model="expiryLastDay"
              />
              <NsButton
                v-if="expiryLastDay"
                type="button"
                kind="ghost"
                size="field"
                class="no-end-date"
                @click="expiryLastDay = ''"
                >{{ $t("accounts.no_end_date") }}</NsButton
              >
            </div>
            <p class="bx--form__helper-text mg-bottom-sm">
              {{ $t("accounts.last_day_helper") }}
            </p>
          </fieldset>
          <NsInlineNotification
            v-if="error.setAccountExpiry"
            kind="error"
            :title="$t('action.set-account-expiry')"
            :description="error.setAccountExpiry"
            :showCloseButton="false"
          />
          <div class="mg-top">
            <NsToggle
              value="rightsAllowInternet"
              :label="$t('accounts.allow_internet')"
              v-model="rightsAllowInternetShown"
              :disabled="editSaving || !internetUsable"
              class="mg-bottom-sm"
            >
              <template slot="text-left">{{
                $t("settings.disabled")
              }}</template>
              <template slot="text-right">{{
                $t("settings.enabled")
              }}</template>
            </NsToggle>
            <p
              v-if="hubSettingsRead && !fullTunnel"
              class="bx--form__helper-text"
            >
              {{ $t(rightWhenOn(savedRights.allow_internet)) }}
            </p>
            <p v-else class="bx--form__helper-text">
              {{ $t("accounts.allow_internet_helper") }}
            </p>
            <NsToggle
              value="rightsAllowLan"
              :label="$t('accounts.allow_lan')"
              v-model="rightsAllowLanShown"
              :disabled="editSaving || !lanUsable"
              class="mg-top mg-bottom-sm"
            >
              <template slot="text-left">{{
                $t("settings.disabled")
              }}</template>
              <template slot="text-right">{{
                $t("settings.enabled")
              }}</template>
            </NsToggle>
            <p
              v-if="hubSettingsRead && !lanAccess"
              class="bx--form__helper-text"
            >
              {{ $t(rightWhenOn(savedRights.allow_lan)) }}
            </p>
            <p v-else class="bx--form__helper-text">
              {{ $t("accounts.allow_lan_helper") }}
            </p>
          </div>
          <NsInlineNotification
            v-if="error.setAccountRights"
            kind="error"
            :title="$t('action.set-account-rights')"
            :description="error.setAccountRights"
            :showCloseButton="false"
          />
        </cv-form>
      </template>
      <template slot="secondary-button">{{
        core.$t("common.cancel")
      }}</template>
      <template slot="primary-button">{{ $t("accounts.save") }}</template>
    </NsModal>
    <!-- disable account -->
    <NsModal
      size="default"
      kind="danger"
      :visible="isShownDisableModal"
      :primary-button-disabled="loading.disableAccount"
      :isLoading="loading.disableAccount"
      @modal-hidden="isShownDisableModal = false"
      @primary-click="disableAccount"
    >
      <template slot="title">{{
        $t("accounts.disable_title", { name: currentAccount })
      }}</template>
      <template slot="content">
        <p>{{ $t("accounts.disable_description") }}</p>
      </template>
      <template slot="secondary-button">{{
        core.$t("common.cancel")
      }}</template>
      <template slot="primary-button">{{ $t("accounts.disable") }}</template>
    </NsModal>
    <!-- renew certificate -->
    <NsModal
      size="default"
      kind="danger"
      :visible="isShownRenewModal"
      :primary-button-disabled="loading.renewAccount"
      :isLoading="loading.renewAccount"
      @modal-hidden="isShownRenewModal = false"
      @primary-click="renewAccount"
    >
      <template slot="title">{{ $t("accounts.renew_title") }}</template>
      <template slot="content">
        <p>{{ $t("accounts.renew_description", { name: currentAccount }) }}</p>
      </template>
      <template slot="secondary-button">{{
        core.$t("common.cancel")
      }}</template>
      <template slot="primary-button">{{ $t("accounts.renew") }}</template>
    </NsModal>
    <!-- download the login history of all accounts -->
    <NsModal
      size="default"
      ref="downloadAllModal"
      :visible="isShownDownloadAllModal"
      :isLoading="loading.downloadAllHistory"
      @modal-hidden="hideDownloadAllModal"
      @primary-click="downloadAllHistory"
    >
      <template slot="title">{{ $t("accounts.download_all_title") }}</template>
      <template slot="content">
        <cv-form @submit.prevent="downloadAllHistory">
          <p class="mg-bottom">
            {{ $t("accounts.download_all_description") }}
          </p>
          <!-- cv-date-picker has no disabled prop: the fieldset disables its input -->
          <fieldset
            class="date-fieldset"
            :disabled="loading.downloadAllHistory"
          >
            <div class="date-row mg-bottom period-from">
              <cv-date-picker
                kind="single"
                :cal-options="calOptions"
                :placeholder="datePlaceholder"
                :pattern="datePattern"
                :date-label="$t('accounts.history_from')"
                :invalid-message="periodError"
                v-model="downloadFrom"
              />
              <NsButton
                v-if="downloadFrom"
                type="button"
                kind="ghost"
                size="field"
                class="no-end-date"
                :aria-label="
                  $t('accounts.clear_date') + ': ' + $t('accounts.history_from')
                "
                @click="downloadFrom = ''"
                >{{ $t("accounts.clear_date") }}</NsButton
              >
            </div>
            <div class="date-row">
              <cv-date-picker
                kind="single"
                :cal-options="calOptions"
                :placeholder="datePlaceholder"
                :pattern="datePattern"
                :date-label="$t('accounts.history_to')"
                v-model="downloadTo"
              />
              <NsButton
                v-if="downloadTo"
                type="button"
                kind="ghost"
                size="field"
                class="no-end-date"
                :aria-label="
                  $t('accounts.clear_date') + ': ' + $t('accounts.history_to')
                "
                @click="downloadTo = ''"
                >{{ $t("accounts.clear_date") }}</NsButton
              >
            </div>
            <p class="bx--form__helper-text mg-bottom-sm">
              {{ $t("accounts.download_all_dates_helper") }}
            </p>
            <p class="bx--form__helper-text mg-bottom">
              {{ $t("accounts.download_all_kept") }}
            </p>
          </fieldset>
          <NsInlineNotification
            v-if="error.downloadAllHistory"
            kind="error"
            :title="$t('action.get-login-history')"
            :description="error.downloadAllHistory"
            :showCloseButton="false"
          />
        </cv-form>
      </template>
      <template slot="secondary-button">{{
        core.$t("common.cancel")
      }}</template>
      <template slot="primary-button">{{
        $t("accounts.download_json")
      }}</template>
    </NsModal>
    <!-- login history -->
    <NsModal
      size="large"
      :visible="isShownHistoryModal"
      :primary-button-disabled="
        loading.getLoginHistory || !filteredHistory.length
      "
      @modal-hidden="isShownHistoryModal = false"
      @primary-click="downloadHistory"
    >
      <template slot="title">{{
        $t("accounts.login_history_title", { name: currentAccount })
      }}</template>
      <template slot="content">
        <NsInlineNotification
          v-if="error.getLoginHistory"
          kind="error"
          :title="$t('action.get-login-history')"
          :description="error.getLoginHistory"
          :showCloseButton="false"
        />
        <div class="date-filter">
          <cv-date-picker
            kind="single"
            :cal-options="calOptions"
            :date-label="$t('accounts.history_from')"
            v-model="historyFrom"
            class="interval-date"
          />
          <cv-date-picker
            kind="single"
            :cal-options="calOptions"
            :date-label="$t('accounts.history_to')"
            v-model="historyTo"
            class="interval-date"
          />
        </div>
        <NsDataTable
          v-if="!error.getLoginHistory"
          :allRows="filteredHistory"
          :columns="i18nHistoryColumns"
          :rawColumns="historyColumns"
          :sortable="false"
          :pageSizes="[10, 25, 50, 100]"
          :isSearchable="false"
          :isLoading="loading.getLoginHistory"
          :skeletonRows="5"
          :emptyStateTitle="$t('accounts.no_history')"
          :emptyStateDescription="$t('accounts.no_history_description')"
          :itemsPerPageLabel="core.$t('pagination.items_per_page')"
          :rangeOfTotalItemsLabel="core.$t('pagination.range_of_total_items')"
          :ofTotalPagesLabel="core.$t('pagination.of_total_pages')"
          :backwardText="core.$t('pagination.previous_page')"
          :forwardText="core.$t('pagination.next_page')"
          :pageNumberLabel="core.$t('pagination.page_number')"
          @updatePage="historyPage = $event"
        >
          <template slot="data">
            <cv-data-table-row
              v-for="(event, index) in historyPage"
              :key="index"
            >
              <cv-data-table-cell>{{
                formatTimestamp(event.time)
              }}</cv-data-table-cell>
              <cv-data-table-cell>
                <NsTag
                  :label="$t('accounts.event_' + event.event)"
                  :kind="eventKind(event.event)"
                />
              </cv-data-table-cell>
              <cv-data-table-cell>{{
                event.address || "-"
              }}</cv-data-table-cell>
              <cv-data-table-cell>{{ eventDetail(event) }}</cv-data-table-cell>
            </cv-data-table-row>
          </template>
        </NsDataTable>
      </template>
      <template slot="secondary-button">{{ core.$t("common.close") }}</template>
      <template slot="primary-button">{{
        $t("accounts.download_json")
      }}</template>
    </NsModal>
    <!-- remove -->
    <NsDangerDeleteModal
      :isShown="isShownRemoveModal"
      :name="currentAccount"
      :title="$t('accounts.remove_title')"
      :warning="core.$t('common.please_read_carefully')"
      :description="$t('accounts.remove_description', { name: currentAccount })"
      :typeToConfirm="
        core.$t('common.type_to_confirm', { name: currentAccount })
      "
      :isErrorShown="!!error.removeAccount"
      :errorTitle="$t('action.remove-account')"
      :errorDescription="error.removeAccount"
      @hide="isShownRemoveModal = false"
      @confirmDelete="removeAccount"
    />
  </cv-grid>
</template>

<script>
import QRCode from "qrcode";
import { mapState } from "vuex";
import {
  QueryParamService,
  UtilService,
  TaskService,
  IconService,
  PageTitleService,
} from "@nethserver/ns8-ui-lib";
import ModuleTask from "@/mixins/moduleTask";
import SpokeEmptyState from "@/components/SpokeEmptyState.vue";
import { canOpenCompressed, createSealKey, openSealed } from "@/lib/seal";
import { lastDays, periodToSeconds } from "@/lib/period";
import { calendarOptions } from "@/lib/calendar";
import {
  lastDayToExpiresAt,
  lastSecond,
  expiresAtToLastDay,
} from "@/lib/expiry";
import Download20 from "@carbon/icons-vue/es/download/20";
import Password20 from "@carbon/icons-vue/es/password/20";
import Logout20 from "@carbon/icons-vue/es/logout/20";
import RecentlyViewed20 from "@carbon/icons-vue/es/recently-viewed/20";
import Power20 from "@carbon/icons-vue/es/power/20";
import Renew20 from "@carbon/icons-vue/es/renew/20";
import Edit20 from "@carbon/icons-vue/es/edit/20";

export default {
  name: "Accounts",
  components: { SpokeEmptyState },
  mixins: [
    TaskService,
    IconService,
    UtilService,
    QueryParamService,
    PageTitleService,
    ModuleTask,
  ],
  pageTitle() {
    return this.$t("accounts.title") + " - " + this.appName;
  },
  data() {
    return {
      q: {
        page: "accounts",
      },
      urlCheckInterval: null,
      listAgainTimer: null,
      Download20,
      Password20,
      Logout20,
      RecentlyViewed20,
      Power20,
      Renew20,
      Edit20,
      isShownRenewModal: false,
      isShownEditModal: false,
      isShownDisableModal: false,
      newLastDay: "",
      expiryLastDay: "",
      expiryInitialDay: "",
      expiryFailed: false,
      hubSettingsRead: false,
      fullTunnel: false,
      lanAccess: false,
      newAllowInternet: true,
      newAllowLan: true,
      rightsAllowInternet: true,
      rightsAllowLan: true,
      rightsInitial: { allow_internet: true, allow_lan: true },
      rightsFailed: false,
      // The picker defaults to mm/dd/yyyy, the dates here are Y-m-d
      datePlaceholder: "yyyy-mm-dd",
      datePattern: "\\d{4}-\\d{1,2}-\\d{1,2}",
      history: [],
      historyRequest: 0,
      historyPage: [],
      historyColumns: ["time", "event", "address", "detail"],
      historyFrom: "",
      historyTo: "",
      downloadFrom: "",
      downloadTo: "",
      downloadAllRequest: 0,
      totpRequest: 0,
      periodError: "",
      isShownDownloadAllModal: false,
      isShownHistoryModal: false,
      configured: false,
      hub: "",
      authMode: "certificate_password",
      totpRequired: false,
      accounts: [],
      tablePage: [],
      domainUsers: [],
      newName: "",
      currentAccount: "",
      totpAccount: "",
      totpCode: "",
      enrollment: null,
      qrDataUrl: "",
      isShownAddModal: false,
      isShownTotpModal: false,
      isShownResetTotpModal: false,
      isShownRemoveModal: false,
      loading: {
        getConfiguration: false,
        listAccounts: false,
        listDomainUsers: false,
        addAccount: false,
        enrollTotp: false,
        confirmTotp: false,
        resetTotp: false,
        removeAccount: false,
        renewAccount: false,
        setAccountExpiry: false,
        setAccountRights: false,
        disableAccount: false,
        getLoginHistory: false,
        downloadAllHistory: false,
      },
      error: {
        listAccounts: "",
        addAccount: "",
        enrollTotp: "",
        confirmTotp: "",
        removeAccount: "",
        setAccountExpiry: "",
        setAccountRights: "",
        getLoginHistory: "",
        downloadAllHistory: "",
        action: "",
        actionTitle: "",
        name: "",
        code: "",
        expires_at: "",
      },
    };
  },
  computed: {
    ...mapState(["instanceName", "core", "appName"]),
    // A new object only when the language changes: cv-date-picker rebuilds its calendar then
    calOptions() {
      return calendarOptions(this.$i18n.locale);
    },
    passwordMode() {
      return this.authMode === "certificate_password";
    },
    tableColumns() {
      const columns = ["name", "certificate"];
      if (this.passwordMode) {
        columns.push("totp");
      }
      columns.push("session", "expires_at");
      if (this.showReach) {
        columns.push("reach");
      }
      return columns.concat(["last_login"]);
    },
    // Most hubs open neither exit: every account would read "Web apps"
    showReach() {
      return this.fullTunnel || this.lanAccess;
    },
    // The table sorts on row properties: give it the text shown
    accountRows() {
      return this.accounts.map((account) => ({
        ...account,
        reach: this.reachLabel(account),
      }));
    },
    // A right gives nothing while its hub setting is off or not read yet
    internetUsable() {
      return this.hubSettingsRead && this.fullTunnel;
    },
    lanUsable() {
      return this.hubSettingsRead && this.lanAccess;
    },
    // The toggle shows off when unusable, the saved right stays as it is
    newAllowInternetShown: {
      get() {
        return this.internetUsable && this.newAllowInternet;
      },
      set(value) {
        this.newAllowInternet = value;
      },
    },
    newAllowLanShown: {
      get() {
        return this.lanUsable && this.newAllowLan;
      },
      set(value) {
        this.newAllowLan = value;
      },
    },
    rightsAllowInternetShown: {
      get() {
        return this.internetUsable && this.rightsAllowInternet;
      },
      set(value) {
        this.rightsAllowInternet = value;
      },
    },
    rightsAllowLanShown: {
      get() {
        return this.lanUsable && this.rightsAllowLan;
      },
      set(value) {
        this.rightsAllowLan = value;
      },
    },
    // After a failure the same values may be sent again
    rightsSavable() {
      return this.rightsChanged || this.rightsFailed;
    },
    expirySavable() {
      return this.expiryLastDay !== this.expiryInitialDay || this.expiryFailed;
    },
    editSavable() {
      return this.expirySavable || this.rightsSavable;
    },
    editSaving() {
      return this.loading.setAccountExpiry || this.loading.setAccountRights;
    },
    // The freshest saved rights of the account in the modal
    savedRights() {
      return (
        this.accounts.find((account) => account.name === this.currentAccount) ||
        this.rightsInitial
      );
    },
    rightsChanged() {
      return (
        this.rightsAllowInternet !== this.rightsInitial.allow_internet ||
        this.rightsAllowLan !== this.rightsInitial.allow_lan
      );
    },
    filteredHistory() {
      // Local dates: the admin picks days of the browser time zone
      const from = this.historyFrom
        ? new Date(this.historyFrom + "T00:00:00").getTime() / 1000
        : -Infinity;
      const to = this.historyTo
        ? new Date(this.historyTo + "T23:59:59").getTime() / 1000
        : Infinity;
      return this.history.filter(
        (event) => event.time >= from && event.time <= to
      );
    },
    i18nHistoryColumns() {
      return this.historyColumns.map((column) =>
        this.$t("accounts.history_" + column)
      );
    },
    i18nTableColumns() {
      return this.tableColumns.map((column) =>
        this.$t("accounts.column_" + column)
      );
    },
    userOptions() {
      const taken = new Set(this.accounts.map((account) => account.name));
      return this.domainUsers
        .filter((user) => !taken.has(user.user))
        .map((user) => ({
          name: user.user,
          label: user.display_name
            ? `${user.user} (${user.display_name})`
            : user.user,
          value: user.user,
        }));
    },
  },
  created() {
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
    clearTimeout(this.listAgainTimer);
    this.downloadAllRequest++;
    this.totpRequest++;
  },
  methods: {
    getConfiguration() {
      this.loading.getConfiguration = true;
      this.runModuleTask({
        action: "get-configuration",
        completed: (config) => {
          if (config.mode === "spoke") {
            // The users of a spoke connect to its hub
            this.hub = config.hub;
            this.loading.getConfiguration = false;
            return;
          }
          this.configured = config.configured;
          this.authMode = config.auth_mode;
          this.totpRequired = config.totp_required;
          this.fullTunnel = config.full_tunnel === true;
          this.lanAccess = config.lan_access === true;
          this.hubSettingsRead = true;
          this.loading.getConfiguration = false;
          if (this.configured) {
            this.listAccounts();
          }
        },
        aborted: (message) => {
          this.error.listAccounts = message;
          this.loading.getConfiguration = false;
        },
        failed: (message) => {
          this.error.listAccounts = message;
          this.loading.getConfiguration = false;
        },
      });
    },
    listAccounts() {
      this.loading.listAccounts = true;
      this.error.listAccounts = "";
      this.runModuleTask({
        action: "list-accounts",
        completed: (accounts) => {
          // Older backends send none of these: no date, not expired, both rights
          this.accounts = accounts.map((account) => ({
            ...account,
            expires_at: account.expires_at || "",
            expired: !!account.expired,
            allow_internet: account.allow_internet !== false,
            allow_lan: account.allow_lan !== false,
          }));
          this.loading.listAccounts = false;
        },
        aborted: (message) => {
          this.error.listAccounts = message;
          this.loading.listAccounts = false;
        },
        failed: (message) => {
          this.error.listAccounts = message;
          this.loading.listAccounts = false;
        },
      });
    },
    showAddModal() {
      this.newName = "";
      this.newLastDay = "";
      this.newAllowInternet = true;
      this.newAllowLan = true;
      this.error.name = "";
      this.error.expires_at = "";
      this.error.addAccount = "";
      this.isShownAddModal = true;
      if (this.passwordMode) {
        this.loading.listDomainUsers = true;
        this.runModuleTask({
          action: "list-domain-users",
          completed: (users) => {
            this.domainUsers = users;
            this.loading.listDomainUsers = false;
          },
          aborted: (message) => {
            this.error.addAccount = message;
            this.loading.listDomainUsers = false;
          },
          failed: (message) => {
            this.error.addAccount = message;
            this.loading.listDomainUsers = false;
          },
        });
      }
    },
    addAccount() {
      // Same condition as the Add button: Enter in the name field calls this too
      if (!this.newName || this.loading.addAccount) {
        return;
      }
      this.loading.addAccount = true;
      this.error.name = "";
      this.error.expires_at = "";
      this.error.addAccount = "";
      const data = { name: this.newName };
      // A disabled toggle sends nothing: the account gets the default, both rights
      if (this.internetUsable) {
        data.allow_internet = this.newAllowInternet;
      }
      if (this.lanUsable) {
        data.allow_lan = this.newAllowLan;
      }
      if (this.newLastDay) {
        data.expires_at = lastDayToExpiresAt(this.newLastDay);
      }
      this.runModuleTask({
        action: "add-account",
        data,
        completed: () => {
          this.loading.addAccount = false;
          this.isShownAddModal = false;
          this.listAccounts();
        },
        validationFailed: (errors) => {
          this.loading.addAccount = false;
          if (errors[0].field === "expires_at") {
            this.error.expires_at = "accounts." + errors[0].error;
          } else {
            this.error.name = "accounts." + errors[0].error;
          }
        },
        aborted: (message) => {
          this.error.addAccount = message;
          this.loading.addAccount = false;
        },
        failed: (message) => {
          this.error.addAccount = message;
          this.loading.addAccount = false;
        },
      });
    },
    // The server drops a killed session within 5 s: the list read at once still shows it
    listAccountsTwice() {
      this.listAccounts();
      clearTimeout(this.listAgainTimer);
      this.listAgainTimer = setTimeout(() => this.listAccounts(), 6000);
    },
    rightWhenOn(saved) {
      return saved
        ? "accounts.off_in_settings"
        : "accounts.off_in_settings_and_user";
    },
    lastSecond,
    formatTimestamp(seconds) {
      return seconds ? new Date(seconds * 1000).toLocaleString() : "-";
    },
    eventKind(event) {
      return (
        { login: "green", logout: "gray", refused: "red" }[event] || "gray"
      );
    },
    eventDetail(event) {
      if (event.event === "refused") {
        return this.$t("accounts.reason_" + event.reason);
      }
      if (event.event === "logout") {
        return this.$t("accounts.session_summary", {
          duration: this.$options.filters.secondsFormat(event.duration),
          received: this.$options.filters.byteFormat(event.bytes_received),
          sent: this.$options.filters.byteFormat(event.bytes_sent),
        });
      }
      return event.vpn_address || "-";
    },
    async showHistoryModal(row) {
      // A late answer of an older opening must not touch the window
      const request = ++this.historyRequest;
      this.currentAccount = row.name;
      this.history = [];
      this.historyFrom = "";
      this.historyTo = "";
      this.error.getLoginHistory = "";
      this.isShownHistoryModal = true;
      this.loading.getLoginHistory = true;
      if (!canOpenCompressed()) {
        this.error.getLoginHistory = this.$t("accounts.browser_not_supported");
        this.loading.getLoginHistory = false;
        return;
      }
      let seal;
      try {
        seal = await createSealKey();
      } catch (e) {
        if (request === this.historyRequest) {
          this.error.getLoginHistory = this.$t(
            "accounts.browser_not_supported"
          );
          this.loading.getLoginHistory = false;
        }
        return;
      }
      if (request !== this.historyRequest) {
        return;
      }
      const fail = (message) => {
        if (request !== this.historyRequest) {
          return;
        }
        this.error.getLoginHistory = message;
        this.loading.getLoginHistory = false;
      };
      this.runModuleTask({
        action: "get-login-history",
        data: { name: row.name, public_key: seal.publicKey },
        isNotificationHidden: true,
        completed: async (sealed) => {
          try {
            const result = await openSealed(sealed, seal.privateKey);
            if (request !== this.historyRequest) {
              return;
            }
            this.history = result.events;
            this.loading.getLoginHistory = false;
          } catch (e) {
            fail(this.$t("accounts.decryption_failed"));
          }
        },
        validationFailed: (errors) => {
          fail(this.$t("accounts." + errors[0].error));
        },
        aborted: fail,
        failed: fail,
      });
    },
    saveBlob(blob, filename) {
      const link = document.createElement("a");
      link.href = URL.createObjectURL(blob);
      link.download = filename;
      link.click();
      URL.revokeObjectURL(link.href);
    },
    saveJson(data, filename) {
      this.saveBlob(
        new Blob([JSON.stringify(data, null, 2)], { type: "application/json" }),
        filename
      );
    },
    historyFileDate() {
      // Local date and time: two downloads the same day get two names
      const now = new Date();
      const pad = (n) => String(n).padStart(2, "0");
      return (
        `${now.getFullYear()}-${pad(now.getMonth() + 1)}-${pad(
          now.getDate()
        )}` + `_${pad(now.getHours())}${pad(now.getMinutes())}`
      );
    },
    downloadHistory() {
      this.saveJson(
        this.filteredHistory,
        `${this.instanceName}-login-history-user-${
          this.currentAccount
        }-${this.historyFileDate()}.json`
      );
    },
    showDownloadAllModal() {
      const days = lastDays(30);
      this.downloadAllRequest++;
      this.downloadFrom = days.first;
      this.downloadTo = days.last;
      this.periodError = "";
      this.error.downloadAllHistory = "";
      this.loading.downloadAllHistory = false;
      this.isShownDownloadAllModal = true;
    },
    hideDownloadAllModal() {
      // A late answer must not save a file or touch a reopened window
      this.downloadAllRequest++;
      this.loading.downloadAllHistory = false;
      this.isShownDownloadAllModal = false;
    },
    async downloadAllHistory() {
      if (this.loading.downloadAllHistory) {
        return;
      }
      const request = ++this.downloadAllRequest;
      this.periodError = "";
      this.error.downloadAllHistory = "";
      if (!canOpenCompressed()) {
        this.error.downloadAllHistory = this.$t(
          "accounts.browser_not_supported"
        );
        return;
      }
      this.loading.downloadAllHistory = true;
      // Escape must still reach the window: the button loses the focus
      this.$refs.downloadAllModal.$el.focus();
      const fail = (message, onPeriod = false) => {
        if (request !== this.downloadAllRequest) {
          return;
        }
        if (onPeriod) {
          this.periodError = message;
        } else {
          this.error.downloadAllHistory = message;
        }
        this.loading.downloadAllHistory = false;
        this.$nextTick(() => {
          const button = this.$refs.downloadAllModal.$el.querySelector(
            ".bx--modal-footer .bx--btn--primary"
          );
          if (button) {
            button.focus();
          }
        });
      };
      let seal;
      try {
        seal = await createSealKey();
      } catch (e) {
        fail(this.$t("accounts.browser_not_supported"));
        return;
      }
      if (request !== this.downloadAllRequest) {
        return;
      }
      this.runModuleTask({
        action: "get-login-history",
        data: {
          ...periodToSeconds(this.downloadFrom, this.downloadTo),
          public_key: seal.publicKey,
        },
        isNotificationHidden: true,
        completed: async (sealed) => {
          try {
            const result = await openSealed(sealed, seal.privateKey);
            if (request !== this.downloadAllRequest) {
              return;
            }
            this.saveJson(
              result.events,
              `${
                this.instanceName
              }-login-history-all-users-${this.historyFileDate()}.json`
            );
            this.loading.downloadAllHistory = false;
            this.isShownDownloadAllModal = false;
          } catch (e) {
            fail(this.$t("accounts.decryption_failed"));
          }
        },
        validationFailed: (errors) => {
          const code = errors[0].error;
          if (code === "invalid_period") {
            fail(this.$t("accounts.invalid_period"), true);
          } else if (code === "history_too_large") {
            fail(this.$t("accounts.period_too_large"), true);
          } else {
            fail(this.$t("accounts." + code));
          }
        },
        aborted: fail,
        failed: fail,
      });
    },
    actionFailed(action) {
      return (message) => {
        this.error.actionTitle = this.$t("action." + action);
        this.error.action = message;
      };
    },
    async downloadProfile(row, format = "ovpn") {
      this.error.action = "";
      const fail = this.actionFailed("download-client-config");
      let seal;
      try {
        seal = await createSealKey();
      } catch (e) {
        fail(this.$t("accounts.browser_not_supported"));
        return;
      }
      this.runModuleTask({
        action: "download-client-config",
        data: { name: row.name, format, public_key: seal.publicKey },
        // The profile holds the private key of the client
        isNotificationHidden: true,
        completed: async (sealed) => {
          try {
            const result = await openSealed(sealed, seal.privateKey);
            const blob = result.archive
              ? new Blob(
                  [
                    Uint8Array.from(atob(result.archive), (c) =>
                      c.charCodeAt(0)
                    ),
                  ],
                  { type: "application/zip" }
                )
              : new Blob([result.profile], {
                  type: "application/x-openvpn-profile",
                });
            this.saveBlob(blob, result.filename);
          } catch (e) {
            fail(this.$t("accounts.profile_decryption_failed"));
          }
        },
        validationFailed: (errors) => {
          fail(this.$t("accounts." + errors[0].error));
        },
        aborted: fail,
        failed: fail,
      });
    },
    async startEnrollment(row) {
      const request = ++this.totpRequest;
      this.totpAccount = row.name;
      this.totpCode = "";
      this.enrollment = null;
      this.qrDataUrl = "";
      this.error.enrollTotp = "";
      this.error.confirmTotp = "";
      this.error.code = "";
      this.isShownTotpModal = true;
      this.loading.confirmTotp = false;
      this.loading.enrollTotp = true;
      const fail = (message) => {
        if (request !== this.totpRequest) {
          return;
        }
        this.error.enrollTotp = message;
        this.loading.enrollTotp = false;
      };
      let seal;
      try {
        seal = await createSealKey();
      } catch (e) {
        fail(this.$t("accounts.browser_not_supported"));
        return;
      }
      if (request !== this.totpRequest) {
        return;
      }
      this.runModuleTask({
        action: "enroll-totp",
        data: { name: row.name, public_key: seal.publicKey },
        isNotificationHidden: true,
        completed: async (sealed) => {
          try {
            const result = await openSealed(sealed, seal.privateKey);
            const qrDataUrl = await QRCode.toDataURL(result.uri, { margin: 1 });
            if (request !== this.totpRequest) {
              return;
            }
            this.enrollment = result;
            this.qrDataUrl = qrDataUrl;
            this.loading.enrollTotp = false;
            this.$nextTick(() => this.focusElement("code"));
          } catch (e) {
            fail(this.$t("accounts.decryption_failed"));
          }
        },
        validationFailed: (errors) => {
          fail(this.$t("accounts." + errors[0].error));
        },
        aborted: fail,
        failed: fail,
      });
    },
    hideTotpModal() {
      // A late answer must not bring the secret back or touch a reopened window
      this.totpRequest++;
      this.isShownTotpModal = false;
      this.loading.enrollTotp = false;
      this.loading.confirmTotp = false;
      // Forget the secret: it cannot be shown again
      this.enrollment = null;
      this.qrDataUrl = "";
      this.totpCode = "";
    },
    confirmTotp() {
      if (!/^\d{6}$/.test(this.totpCode)) {
        return;
      }
      const request = this.totpRequest;
      this.loading.confirmTotp = true;
      this.error.code = "";
      this.error.confirmTotp = "";
      const fail = (message) => {
        if (request !== this.totpRequest) {
          return;
        }
        this.error.confirmTotp = message;
        this.loading.confirmTotp = false;
      };
      this.runModuleTask({
        action: "confirm-totp",
        data: { name: this.totpAccount, code: this.totpCode },
        completed: () => {
          if (request === this.totpRequest) {
            this.hideTotpModal();
          }
          this.listAccounts();
        },
        validationFailed: (errors) => {
          if (request !== this.totpRequest) {
            return;
          }
          this.loading.confirmTotp = false;
          this.error.code = "accounts." + errors[0].error;
        },
        aborted: fail,
        failed: fail,
      });
    },
    showResetTotpModal(row) {
      this.currentAccount = row.name;
      this.isShownResetTotpModal = true;
    },
    resetTotp() {
      this.loading.resetTotp = true;
      this.runModuleTask({
        action: "reset-totp",
        data: { name: this.currentAccount },
        completed: () => {
          this.loading.resetTotp = false;
          this.isShownResetTotpModal = false;
          this.listAccounts();
        },
        validationFailed: (errors) => {
          this.loading.resetTotp = false;
          this.isShownResetTotpModal = false;
          this.actionFailed("reset-totp")(
            this.$t("accounts." + errors[0].error)
          );
          this.listAccounts();
        },
        aborted: (message) => {
          this.loading.resetTotp = false;
          this.isShownResetTotpModal = false;
          this.actionFailed("reset-totp")(message);
        },
        failed: (message) => {
          this.loading.resetTotp = false;
          this.isShownResetTotpModal = false;
          this.actionFailed("reset-totp")(message);
        },
      });
    },
    accountLabels(row) {
      // The words shown in the row, in the language of the page
      return [
        row.name,
        this.$t("accounts.certificate_" + row.certificate),
        this.$t(
          row.totp_enrolled
            ? "accounts.totp_enrolled"
            : "accounts.totp_not_enrolled"
        ),
        this.$t(
          row.disabled
            ? "accounts.disabled"
            : row.connected
            ? "accounts.connected"
            : "accounts.not_connected"
        ),
        this.$t(row.disabled ? "accounts.disabled" : "accounts.enabled"),
        this.formatTimestamp(row.last_login),
        this.formatTimestamp(lastSecond(row.expires_at)),
        row.expired ? this.$t("accounts.expired") : "",
        this.showReach ? this.reachLabel(row) : "",
      ];
    },
    // What works now: the right of the account and the setting of the hub
    reachLabel(row) {
      const internet = row.allow_internet && this.fullTunnel;
      const lan = row.allow_lan && this.lanAccess;
      if (internet && lan) {
        return this.$t("accounts.reach_all");
      }
      if (internet) {
        return this.$t("accounts.reach_internet");
      }
      if (lan) {
        return this.$t("accounts.reach_lan");
      }
      return this.$t("accounts.reach_apps");
    },
    searchAccounts(query) {
      const text = query.trim().toLowerCase();
      if (!text) {
        return this.accountRows;
      }
      return this.accountRows.filter((row) =>
        this.accountLabels(row).some((label) =>
          label.toLowerCase().includes(text)
        )
      );
    },
    showEditModal(row) {
      this.currentAccount = row.name;
      this.expiryInitialDay = expiresAtToLastDay(row.expires_at);
      this.expiryLastDay = this.expiryInitialDay;
      this.expiryFailed = false;
      this.rightsInitial = {
        allow_internet: row.allow_internet,
        allow_lan: row.allow_lan,
      };
      this.rightsAllowInternet = row.allow_internet;
      this.rightsAllowLan = row.allow_lan;
      this.rightsFailed = false;
      this.error.expires_at = "";
      this.error.setAccountExpiry = "";
      this.error.setAccountRights = "";
      this.isShownEditModal = true;
    },
    saveAccount() {
      // Same condition as the Save button: Enter in the date field calls this too
      if (!this.editSavable || this.editSaving) {
        return;
      }
      this.error.expires_at = "";
      this.error.setAccountExpiry = "";
      this.error.setAccountRights = "";
      // The date goes first: a refused date must stop the permissions
      if (this.expirySavable) {
        this.setAccountExpiry();
      } else {
        this.setAccountRights(false);
      }
    },
    // The generic error has no final period
    addNote(message, key) {
      const end = /[.!?:]$/.test(message) ? " " : ". ";
      return message + end + this.$t(key);
    },
    editSaved() {
      this.isShownEditModal = false;
      this.listAccountsTwice();
    },
    setAccountExpiry() {
      // An unchanged day is never sent, unless it failed: it would round a time set from the API
      const lastDay = this.expiryLastDay;
      this.loading.setAccountExpiry = true;
      const failed = (message) => {
        this.loading.setAccountExpiry = false;
        this.expiryFailed = true;
        this.error.setAccountExpiry = this.rightsSavable
          ? this.addNote(message, "accounts.rights_not_sent")
          : message;
        // The date may be saved even if the action failed later
        this.listAccounts();
      };
      this.runModuleTask({
        action: "set-account-expiry",
        data: {
          name: this.currentAccount,
          expires_at: lastDayToExpiresAt(lastDay),
        },
        completed: () => {
          this.loading.setAccountExpiry = false;
          this.expiryInitialDay = lastDay;
          this.expiryFailed = false;
          if (this.rightsSavable) {
            this.setAccountRights(true);
          } else {
            this.editSaved();
          }
        },
        validationFailed: (errors) => {
          this.loading.setAccountExpiry = false;
          if (errors[0].field === "expires_at") {
            this.error.expires_at = "accounts." + errors[0].error;
          } else {
            this.error.setAccountExpiry = this.$t(
              "accounts." + errors[0].error
            );
          }
        },
        aborted: failed,
        failed,
      });
    },
    setAccountRights(afterExpiry) {
      this.loading.setAccountRights = true;
      // A disabled toggle keeps the saved right of the last list read, not the off it shows
      const saved = this.savedRights;
      // The date is already saved: say it next to the error
      const withNote = (message) =>
        afterExpiry
          ? this.addNote(message, "accounts.expiry_saved_rights_failed")
          : message;
      // A saved date may have closed the session
      const listAgain = () =>
        afterExpiry ? this.listAccountsTwice() : this.listAccounts();
      const failed = (message) => {
        this.error.setAccountRights = withNote(message);
        this.loading.setAccountRights = false;
        this.rightsFailed = true;
        // The rights may be saved even if the action failed later
        listAgain();
      };
      this.runModuleTask({
        action: "set-account-rights",
        data: {
          name: this.currentAccount,
          allow_internet: this.internetUsable
            ? this.rightsAllowInternet
            : saved.allow_internet,
          allow_lan: this.lanUsable ? this.rightsAllowLan : saved.allow_lan,
        },
        completed: () => {
          this.loading.setAccountRights = false;
          this.editSaved();
        },
        // The permissions have no field: show every field error in the notification
        validationFailed: (errors) => {
          this.loading.setAccountRights = false;
          this.error.setAccountRights = withNote(
            this.$t("accounts." + errors[0].error)
          );
          if (afterExpiry) {
            listAgain();
          }
        },
        aborted: failed,
        failed,
      });
    },
    showRenewModal(row) {
      this.currentAccount = row.name;
      this.isShownRenewModal = true;
    },
    renewAccount() {
      this.loading.renewAccount = true;
      this.error.action = "";
      const done = () => {
        this.loading.renewAccount = false;
        this.isShownRenewModal = false;
        this.listAccounts();
      };
      this.runModuleTask({
        action: "renew-account",
        data: { name: this.currentAccount },
        isNotificationHidden: false,
        completed: done,
        validationFailed: (errors) => {
          done();
          this.actionFailed("renew-account")(
            this.$t("accounts." + errors[0].error)
          );
        },
        aborted: (message) => {
          done();
          this.actionFailed("renew-account")(message);
        },
        failed: (message) => {
          done();
          this.actionFailed("renew-account")(message);
        },
      });
    },
    enableAccount(row) {
      this.error.action = "";
      this.runModuleTask({
        action: "enable-account",
        data: { name: row.name },
        title: this.$t("accounts.enable_title", { name: row.name }),
        isNotificationHidden: false,
        completed: () => this.listAccounts(),
        validationFailed: (errors) => {
          this.actionFailed("enable-account")(
            this.$t("accounts." + errors[0].error)
          );
          this.listAccounts();
        },
        aborted: this.actionFailed("enable-account"),
        failed: this.actionFailed("enable-account"),
      });
    },
    showDisableModal(row) {
      this.currentAccount = row.name;
      this.isShownDisableModal = true;
    },
    disableAccount() {
      const name = this.currentAccount;
      this.loading.disableAccount = true;
      this.error.action = "";
      const done = () => {
        this.loading.disableAccount = false;
        this.isShownDisableModal = false;
      };
      this.runModuleTask({
        action: "disable-account",
        data: { name },
        title: this.$t("accounts.disable_title", { name }),
        isNotificationHidden: false,
        completed: () => {
          done();
          this.listAccountsTwice();
        },
        validationFailed: (errors) => {
          done();
          this.actionFailed("disable-account")(
            this.$t("accounts." + errors[0].error)
          );
          this.listAccounts();
        },
        aborted: (message) => {
          done();
          this.actionFailed("disable-account")(message);
          // The account may be disabled with its session still open
          this.listAccounts();
        },
        failed: (message) => {
          done();
          this.actionFailed("disable-account")(message);
        },
      });
    },
    killSession(row) {
      this.runModuleTask({
        action: "kill-session",
        data: { name: row.name },
        completed: () => this.listAccounts(),
        validationFailed: (errors) => {
          this.actionFailed("kill-session")(
            this.$t("accounts." + errors[0].error)
          );
          this.listAccounts();
        },
        aborted: this.actionFailed("kill-session"),
        failed: this.actionFailed("kill-session"),
      });
    },
    showRemoveModal(row) {
      this.currentAccount = row.name;
      this.error.removeAccount = "";
      this.isShownRemoveModal = true;
    },
    removeAccount() {
      this.loading.removeAccount = true;
      this.error.removeAccount = "";
      this.runModuleTask({
        action: "remove-account",
        data: { name: this.currentAccount },
        isNotificationHidden: false,
        completed: () => {
          this.loading.removeAccount = false;
          this.isShownRemoveModal = false;
          this.listAccounts();
        },
        validationFailed: (errors) => {
          this.error.removeAccount = this.$t("accounts." + errors[0].error);
          this.loading.removeAccount = false;
          this.listAccounts();
        },
        aborted: (message) => {
          this.error.removeAccount = message;
          this.loading.removeAccount = false;
        },
        failed: (message) => {
          this.error.removeAccount = message;
          this.loading.removeAccount = false;
        },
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

.mg-top {
  margin-top: $spacing-06;
}

.toolbar {
  display: flex;
  flex-wrap: wrap;
  gap: $spacing-05;
  margin-bottom: $spacing-05;
}

.date-filter {
  display: flex;
  flex-wrap: wrap;
  gap: $spacing-05;
  margin-bottom: $spacing-05;
}

// The modal body scrolls: leave room so the user list opens without being cut
.add-form {
  min-height: 22rem;
}

.date-fieldset {
  border: 0;
  margin: 0;
  padding: 0;
  min-width: 0;
}

// The button sits next to the input, level with it, not with the label
.date-row {
  display: flex;
  flex-wrap: wrap;
  align-items: flex-start;
  column-gap: $spacing-03;
}

.date-row ::v-deep .bx--form-item {
  flex: 0 1 auto;
}

// The label line: 0.75rem text, 1rem line, 0.5rem below
.date-row .no-end-date {
  margin-top: 1.5rem;
}

// A narrow modal has no room for both: the button goes under the field
@media (max-width: $breakpoint-medium) {
  .date-row {
    flex-direction: column;
    row-gap: $spacing-03;
  }

  .date-row .no-end-date {
    margin-top: 0;
  }
}

// A long error must not widen the picker and push the button away
.period-from ::v-deep .bx--form-requirement {
  max-width: 18rem;
}

// Carbon greys the disabled input, not its label and helper
.date-fieldset:disabled ::v-deep .bx--label,
.date-fieldset:disabled .bx--form__helper-text {
  color: $disabled-02;
}

// The danger prop is red only on hover: show the risk before it
.cut-off
  ::v-deep
  .bx--overflow-menu-options__btn:not(:disabled):not(:hover):not(:focus)
  svg {
  fill: $danger-01;
}

.qr img {
  width: 12rem;
  height: 12rem;
  image-rendering: pixelated;
}
</style>
