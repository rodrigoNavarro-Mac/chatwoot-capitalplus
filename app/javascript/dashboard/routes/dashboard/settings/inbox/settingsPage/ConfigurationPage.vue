<script>
import { mapGetters } from 'vuex';
import { useAlert } from 'dashboard/composables';
import { useWhatsappEmbeddedSignup } from 'dashboard/composables/useWhatsappEmbeddedSignup';
import whatsappChannel from 'dashboard/api/channel/whatsappChannel';
import inboxMixin from 'shared/mixins/inboxMixin';
import SettingsFieldSection from 'dashboard/components-next/Settings/SettingsFieldSection.vue';
import SettingsToggleSection from 'dashboard/components-next/Settings/SettingsToggleSection.vue';
import SettingsAccordion from 'dashboard/components-next/Settings/SettingsAccordion.vue';
import ImapSettings from '../ImapSettings.vue';
import SmtpSettings from '../SmtpSettings.vue';
import { useVuelidate } from '@vuelidate/core';
import { required } from '@vuelidate/validators';
import NextButton from 'dashboard/components-next/button/Button.vue';
import Banner from 'dashboard/components-next/banner/Banner.vue';
import TextArea from 'next/textarea/TextArea.vue';
import AddWhatsappNumberModal from './AddWhatsappNumberModal.vue';
import { sanitizeAllowedDomains } from 'dashboard/helper/URLHelper';
import InboxHealthAPI from 'dashboard/api/inboxHealth';
import { templateMatchesInbox } from 'dashboard/helper/templateInboxMatcher';
import NextInput from 'dashboard/components-next/input/Input.vue';
import {
  COMPONENT_TYPES,
  MEDIA_FORMATS,
  findComponentByType,
} from 'dashboard/helper/templateHelper';
import WhatsappBusinessManagementToken from './WhatsappBusinessManagementToken.vue';
import HmacSecretKey from './components/HmacSecretKey.vue';

export default {
  components: {
    SettingsFieldSection,
    SettingsToggleSection,
    SettingsAccordion,
    ImapSettings,
    SmtpSettings,
    NextButton,
    Banner,
    TextArea,
    AddWhatsappNumberModal,
    NextInput,
    WhatsappBusinessManagementToken,
    HmacSecretKey,
  },
  mixins: [inboxMixin],
  props: {
    inbox: {
      type: Object,
      default: () => ({}),
    },
  },
  setup() {
    const { runEmbeddedSignup } = useWhatsappEmbeddedSignup();
    return { v$: useVuelidate(), runEmbeddedSignup };
  },
  data() {
    return {
      hmacMandatory: false,
      allowMobileWebview: false,
      whatsAppInboxAPIKey: '',
      whatsAppAppSecret: '',
      isSyncingTemplates: false,
      isRegisteringWebhook: false,
      allowedDomains: '',
      isUpdatingAllowedDomains: false,
      isSettingDefaults: false,
      showAddNumberModal: false,
      pendingTemplateNames: [],
      mediaUrlDrafts: {},
      mediaNameDrafts: {},
      savingMediaTemplateNames: [],
      isReconfiguring: false,
    };
  },
  validations: {
    whatsAppInboxAPIKey: { required },
    whatsAppAppSecret: { required },
  },
  computed: {
    ...mapGetters({
      isOnChatwootCloud: 'globalConfig/isOnChatwootCloud',
    }),
    isEmbeddedSignupWhatsApp() {
      return this.inbox.provider_config?.source === 'embedded_signup';
    },
    isManualWhatsAppCloud() {
      return (
        this.inbox.provider === 'whatsapp_cloud' &&
        !this.isEmbeddedSignupWhatsApp
      );
    },
    isWhatsAppAppSecretMissing() {
      return !this.inbox.provider_config?.app_secret;
    },
    showWhatsAppReconfigure() {
      return this.isEmbeddedSignupWhatsApp;
    },
    isForwardingEnabled() {
      return !!this.inbox.forwarding_enabled;
    },
    allWhatsappInboxes() {
      return (this.$store.getters['inboxes/getInboxes'] || []).filter(inbox =>
        Array.isArray(inbox.message_templates)
      );
    },
    accountTemplateCatalog() {
      const templatesByKey = new Map();
      this.allWhatsappInboxes.forEach(inbox => {
        (inbox.message_templates || []).forEach(template => {
          const key = `${template.name}__${template.language}`;
          if (!templatesByKey.has(key)) {
            templatesByKey.set(key, template);
          }
        });
      });
      return Array.from(templatesByKey.values());
    },
    assignedTemplateNamesAccountWide() {
      const names = new Set();
      this.allWhatsappInboxes.forEach(inbox => {
        (inbox.template_inbox_assignment_names || []).forEach(name =>
          names.add(name)
        );
      });
      return names;
    },
    unclaimedWhatsappTemplates() {
      return this.accountTemplateCatalog.filter(template => {
        const matchesAnyInbox = this.allWhatsappInboxes.some(candidate =>
          templateMatchesInbox(template.name, candidate.name)
        );
        return (
          !matchesAnyInbox &&
          !this.assignedTemplateNamesAccountWide.has(template.name)
        );
      });
    },
    assignedTemplatesForThisInbox() {
      const assignedNames = this.inbox.template_inbox_assignment_names || [];
      return this.accountTemplateCatalog.filter(template =>
        assignedNames.includes(template.name)
      );
    },
    templatesWithMediaHeaderForThisInbox() {
      const templates =
        this.$store.getters['inboxes/getFilteredWhatsAppTemplates'](
          this.inbox.id
        ) || [];
      return templates.filter(template => {
        const header = findComponentByType(template, COMPONENT_TYPES.HEADER);
        return header && MEDIA_FORMATS.includes(header.format);
      });
    },
  },
  watch: {
    inbox() {
      this.setDefaults();
    },
    templatesWithMediaHeaderForThisInbox: {
      immediate: true,
      handler(templates) {
        templates.forEach(template => {
          if (!(template.name in this.mediaUrlDrafts)) {
            this.mediaUrlDrafts[template.name] =
              this.inbox.template_inbox_media_defaults?.[template.name]
                ?.media_url || '';
          }
          if (!(template.name in this.mediaNameDrafts)) {
            this.mediaNameDrafts[template.name] =
              this.inbox.template_inbox_media_defaults?.[template.name]
                ?.media_name || '';
          }
        });
      },
    },
    allowMobileWebview() {
      if (!this.isSettingDefaults) this.handleMobileWebviewFlag();
    },
    hmacMandatory() {
      if (!this.isSettingDefaults && this.isAWebWidgetInbox)
        this.handleHmacFlag();
    },
  },
  mounted() {
    this.setDefaults();
  },
  methods: {
    setDefaults() {
      this.isSettingDefaults = true;
      this.hmacMandatory = this.inbox.hmac_mandatory || false;
      this.allowMobileWebview = (
        this.inbox.selected_feature_flags || []
      ).includes('allow_mobile_webview');
      this.allowedDomains = this.inbox.allowed_domains || '';
      this.$nextTick(() => {
        this.isSettingDefaults = false;
      });
    },
    handleHmacFlag() {
      this.updateInbox();
    },
    async updateInbox() {
      try {
        const payload = {
          id: this.inbox.id,
          formData: false,
          channel: {
            hmac_mandatory: this.hmacMandatory,
          },
        };
        await this.$store.dispatch('inboxes/updateInbox', payload);
        useAlert(this.$t('INBOX_MGMT.EDIT.API.SUCCESS_MESSAGE'));
      } catch (error) {
        useAlert(this.$t('INBOX_MGMT.EDIT.API.ERROR_MESSAGE'));
      }
    },
    async handleMobileWebviewFlag() {
      try {
        const currentFlags = this.inbox.selected_feature_flags || [];
        const selectedFlags = this.allowMobileWebview
          ? [...currentFlags, 'allow_mobile_webview']
          : currentFlags.filter(f => f !== 'allow_mobile_webview');

        const payload = {
          id: this.inbox.id,
          formData: false,
          channel: {
            selected_feature_flags: selectedFlags,
          },
        };
        await this.$store.dispatch('inboxes/updateInbox', payload);
        useAlert(this.$t('INBOX_MGMT.EDIT.API.SUCCESS_MESSAGE'));
      } catch (error) {
        useAlert(this.$t('INBOX_MGMT.EDIT.API.ERROR_MESSAGE'));
      }
    },
    async updateAllowedDomains() {
      this.isUpdatingAllowedDomains = true;
      const sanitizedAllowedDomains = sanitizeAllowedDomains(
        this.allowedDomains
      );
      try {
        const payload = {
          id: this.inbox.id,
          formData: false,
          channel: {
            allowed_domains: sanitizedAllowedDomains,
          },
        };
        await this.$store.dispatch('inboxes/updateInbox', payload);
        this.allowedDomains = sanitizedAllowedDomains;
        useAlert(this.$t('INBOX_MGMT.EDIT.API.SUCCESS_MESSAGE'));
      } catch (error) {
        useAlert(this.$t('INBOX_MGMT.EDIT.API.ERROR_MESSAGE'));
      } finally {
        this.isUpdatingAllowedDomains = false;
      }
    },
    async updateWhatsAppInboxAPIKey() {
      try {
        const payload = {
          id: this.inbox.id,
          formData: false,
          channel: {},
        };

        payload.channel.provider_config = {
          ...this.inbox.provider_config,
          api_key: this.whatsAppInboxAPIKey,
        };

        await this.$store.dispatch('inboxes/updateInbox', payload);
        useAlert(this.$t('INBOX_MGMT.EDIT.API.SUCCESS_MESSAGE'));
      } catch (error) {
        useAlert(this.$t('INBOX_MGMT.EDIT.API.ERROR_MESSAGE'));
      }
    },
    async updateWhatsAppAppSecret() {
      try {
        const payload = {
          id: this.inbox.id,
          formData: false,
          channel: {
            provider_config: {
              ...this.inbox.provider_config,
              app_secret: this.whatsAppAppSecret,
            },
          },
        };

        await this.$store.dispatch('inboxes/updateInbox', payload);
        this.whatsAppAppSecret = '';
        useAlert(this.$t('INBOX_MGMT.EDIT.API.SUCCESS_MESSAGE'));
      } catch (error) {
        useAlert(this.$t('INBOX_MGMT.EDIT.API.ERROR_MESSAGE'));
      }
    },
    async reconfigureWhatsApp() {
      this.isReconfiguring = true;
      try {
        const credentials = await this.runEmbeddedSignup();
        // User dismissed the Meta popup without completing signup.
        if (!credentials) return;

        await whatsappChannel.reauthorizeWhatsApp({
          inboxId: this.inbox.id,
          ...credentials,
        });
        useAlert(
          this.$t('INBOX_MGMT.SETTINGS_POPUP.WHATSAPP_RECONFIGURE_SUCCESS')
        );
      } catch (error) {
        useAlert(
          this.$t('INBOX_MGMT.SETTINGS_POPUP.WHATSAPP_RECONFIGURE_ERROR')
        );
      } finally {
        this.isReconfiguring = false;
      }
    },
    async syncTemplates() {
      this.isSyncingTemplates = true;
      try {
        await this.$store.dispatch('inboxes/syncTemplates', this.inbox.id);
        useAlert(
          this.$t('INBOX_MGMT.SETTINGS_POPUP.WHATSAPP_TEMPLATES_SYNC_SUCCESS')
        );
      } catch (error) {
        useAlert(this.$t('INBOX_MGMT.EDIT.API.ERROR_MESSAGE'));
      } finally {
        this.isSyncingTemplates = false;
      }
    },
    async assignTemplateToInbox(templateName) {
      this.pendingTemplateNames.push(templateName);
      try {
        await this.$store.dispatch('inboxes/assignWhatsappTemplate', {
          inboxId: this.inbox.id,
          templateName,
        });
      } catch (error) {
        useAlert(this.$t('INBOX_MGMT.EDIT.API.ERROR_MESSAGE'));
      } finally {
        this.pendingTemplateNames = this.pendingTemplateNames.filter(
          name => name !== templateName
        );
      }
    },
    async unassignTemplateFromInbox(templateName) {
      this.pendingTemplateNames.push(templateName);
      try {
        await this.$store.dispatch('inboxes/unassignWhatsappTemplate', {
          inboxId: this.inbox.id,
          templateName,
        });
      } catch (error) {
        useAlert(this.$t('INBOX_MGMT.EDIT.API.ERROR_MESSAGE'));
      } finally {
        this.pendingTemplateNames = this.pendingTemplateNames.filter(
          name => name !== templateName
        );
      }
    },
    getMediaFormat(template) {
      return (
        findComponentByType(template, COMPONENT_TYPES.HEADER)?.format || ''
      );
    },
    async saveTemplateMedia(template) {
      this.savingMediaTemplateNames.push(template.name);
      try {
        await this.$store.dispatch('inboxes/assignWhatsappTemplate', {
          inboxId: this.inbox.id,
          templateName: template.name,
          mediaUrl: this.mediaUrlDrafts[template.name] || '',
          mediaName: this.mediaNameDrafts[template.name] || '',
        });
        useAlert(
          this.$t(
            'INBOX_MGMT.SETTINGS_POPUP.WHATSAPP_TEMPLATE_MEDIA.SAVE_SUCCESS'
          )
        );
      } catch (error) {
        useAlert(this.$t('INBOX_MGMT.EDIT.API.ERROR_MESSAGE'));
      } finally {
        this.savingMediaTemplateNames = this.savingMediaTemplateNames.filter(
          name => name !== template.name
        );
      }
    },
    async registerWebhook() {
      this.isRegisteringWebhook = true;
      try {
        await InboxHealthAPI.registerWebhook(this.inbox.id);
        await this.$store.dispatch('inboxes/get');
        useAlert(
          this.$t('INBOX_MGMT.SETTINGS_POPUP.WHATSAPP_WEBHOOK_REGISTER_SUCCESS')
        );
      } catch (error) {
        useAlert(this.$t('INBOX_MGMT.EDIT.API.ERROR_MESSAGE'));
      } finally {
        this.isRegisteringWebhook = false;
      }
    },
  },
};
</script>

<template>
  <div v-if="isATwilioChannel">
    <SettingsFieldSection
      :label="$t('INBOX_MGMT.ADD.TWILIO.API_CALLBACK.TITLE')"
      :help-text="$t('INBOX_MGMT.ADD.TWILIO.API_CALLBACK.SUBTITLE')"
    >
      <woot-code :script="inbox.callback_webhook_url" lang="html" />
    </SettingsFieldSection>
    <SettingsFieldSection
      v-if="isATwilioWhatsAppChannel"
      :label="$t('INBOX_MGMT.SETTINGS_POPUP.WHATSAPP_TEMPLATES_SYNC_TITLE')"
      :help-text="
        $t('INBOX_MGMT.SETTINGS_POPUP.WHATSAPP_TEMPLATES_SYNC_SUBHEADER')
      "
    >
      <NextButton :disabled="isSyncingTemplates" @click="syncTemplates">
        {{ $t('INBOX_MGMT.SETTINGS_POPUP.WHATSAPP_TEMPLATES_SYNC_BUTTON') }}
      </NextButton>
    </SettingsFieldSection>
  </div>

  <div v-else-if="isALineChannel">
    <SettingsFieldSection
      :label="$t('INBOX_MGMT.ADD.LINE_CHANNEL.API_CALLBACK.TITLE')"
      :help-text="$t('INBOX_MGMT.ADD.LINE_CHANNEL.API_CALLBACK.SUBTITLE')"
    >
      <woot-code :script="inbox.callback_webhook_url" lang="html" />
    </SettingsFieldSection>
  </div>
  <div v-else-if="isAWebWidgetInbox">
    <div class="space-y-4">
      <SettingsToggleSection
        :header="$t('INBOX_MGMT.SETTINGS_POPUP.ALLOWED_DOMAINS.TITLE')"
        :description="
          $t('INBOX_MGMT.SETTINGS_POPUP.ALLOWED_DOMAINS.DESCRIPTION')
        "
        hide-toggle
      >
        <template #editor>
          <TextArea
            v-model="allowedDomains"
            :placeholder="
              $t('INBOX_MGMT.SETTINGS_POPUP.ALLOWED_DOMAINS.PLACEHOLDER')
            "
            auto-height
            resize
            class="w-full [&>div]:!bg-transparent [&>div]:!border-none [&>div]:!border-0 [&>div]:px-0 [&>div]:pb-0 [&>div]:pt-0"
          />
          <div class="mt-3 flex justify-end">
            <NextButton
              :label="$t('INBOX_MGMT.SETTINGS_POPUP.UPDATE')"
              :is-loading="isUpdatingAllowedDomains"
              @click="updateAllowedDomains"
            />
          </div>
        </template>
      </SettingsToggleSection>
      <SettingsToggleSection
        v-model="allowMobileWebview"
        :header="$t('INBOX_MGMT.SETTINGS_POPUP.ALLOW_MOBILE_WEBVIEW.LABEL')"
        :description="
          $t('INBOX_MGMT.SETTINGS_POPUP.ALLOW_MOBILE_WEBVIEW.SUBTITLE')
        "
      />
    </div>

    <SettingsAccordion
      :title="$t('INBOX_MGMT.SETTINGS_POPUP.IDENTITY_VALIDATION.TITLE')"
      class="mt-6"
    >
      <SettingsToggleSection
        :header="$t('INBOX_MGMT.SETTINGS_POPUP.IDENTITY_VALIDATION.TITLE')"
        :description="
          $t('INBOX_MGMT.SETTINGS_POPUP.IDENTITY_VALIDATION.DESCRIPTION')
        "
        hide-toggle
      >
        <template #editor>
          <p class="mb-1 text-sm font-medium text-n-slate-12">
            {{ $t('INBOX_MGMT.SETTINGS_POPUP.IDENTITY_VALIDATION.SECRET_KEY') }}
          </p>
          <HmacSecretKey :inbox="inbox" />
          <p class="mt-1.5 text-label-small text-n-slate-11">
            {{ $t('INBOX_MGMT.SETTINGS_POPUP.HMAC_DESCRIPTION') }}
            <a
              target="_blank"
              rel="noopener noreferrer"
              href="https://www.chatwoot.com/docs/product/channels/live-chat/sdk/identity-validation/"
              class="text-n-blue-11 hover:underline text-label-small"
            >
              {{
                $t('INBOX_MGMT.SETTINGS_POPUP.IDENTITY_VALIDATION.VIEW_DOCS')
              }}
            </a>
          </p>
        </template>
      </SettingsToggleSection>

      <SettingsToggleSection
        v-model="hmacMandatory"
        :header="
          $t('INBOX_MGMT.SETTINGS_POPUP.IDENTITY_VALIDATION.REQUIRE_LABEL')
        "
        :description="
          $t(
            'INBOX_MGMT.SETTINGS_POPUP.IDENTITY_VALIDATION.REQUIRE_DESCRIPTION'
          )
        "
      />
    </SettingsAccordion>
  </div>
  <div v-else-if="isAPIInbox">
    <SettingsFieldSection
      :label="$t('INBOX_MGMT.SETTINGS_POPUP.INBOX_IDENTIFIER')"
      :help-text="$t('INBOX_MGMT.SETTINGS_POPUP.INBOX_IDENTIFIER_SUB_TEXT')"
    >
      <woot-code :script="inbox.inbox_identifier" />
    </SettingsFieldSection>

    <SettingsFieldSection
      :label="$t('INBOX_MGMT.SETTINGS_POPUP.HMAC_VERIFICATION')"
      :help-text="$t('INBOX_MGMT.SETTINGS_POPUP.HMAC_DESCRIPTION')"
    >
      <HmacSecretKey :inbox="inbox" />
    </SettingsFieldSection>
    <SettingsFieldSection
      :label="$t('INBOX_MGMT.SETTINGS_POPUP.HMAC_MANDATORY_VERIFICATION')"
      :help-text="$t('INBOX_MGMT.SETTINGS_POPUP.HMAC_MANDATORY_DESCRIPTION')"
    >
      <div class="flex gap-2 items-center">
        <input
          id="hmacMandatory"
          v-model="hmacMandatory"
          type="checkbox"
          @change="handleHmacFlag"
        />
        <label for="hmacMandatory" class="text-body-main text-n-slate-12">
          {{ $t('INBOX_MGMT.EDIT.ENABLE_HMAC.LABEL') }}
        </label>
      </div>
    </SettingsFieldSection>
  </div>
  <div v-else-if="isAnEmailChannel">
    <div>
      <SettingsFieldSection
        :label="$t('INBOX_MGMT.SETTINGS_POPUP.FORWARD_EMAIL_TITLE')"
        :help-text="
          isForwardingEnabled
            ? $t('INBOX_MGMT.SETTINGS_POPUP.FORWARD_EMAIL_SUB_TEXT')
            : ''
        "
      >
        <woot-code
          v-if="isForwardingEnabled"
          :script="inbox.forward_to_email"
        />
        <div
          v-else
          class="py-2 px-3 bg-n-amber-3 outline-n-amber-4 text-n-amber-11 outline outline-1 -outline-offset-1 rounded-xl"
        >
          <p class="text-body-para mb-0">
            {{ $t('INBOX_MGMT.SETTINGS_POPUP.FORWARD_EMAIL_NOT_CONFIGURED') }}
          </p>
        </div>
      </SettingsFieldSection>
    </div>
    <ImapSettings :inbox="inbox" />
    <SmtpSettings :inbox="inbox" />
  </div>
  <div v-else-if="isAWhatsAppChannel && !isATwilioChannel">
    <div v-if="inbox.provider_config">
      <!-- Embedded Signup Section -->
      <template v-if="isEmbeddedSignupWhatsApp">
        <SettingsFieldSection
          :label="$t('INBOX_MGMT.SETTINGS_POPUP.WHATSAPP_WEBHOOK_TITLE')"
          :help-text="
            $t('INBOX_MGMT.SETTINGS_POPUP.WHATSAPP_WEBHOOK_SUBHEADER')
          "
        >
          <woot-code :script="inbox.provider_config.webhook_verify_token" />
        </SettingsFieldSection>
        <SettingsFieldSection
          v-if="showWhatsAppReconfigure"
          :label="
            $t('INBOX_MGMT.SETTINGS_POPUP.WHATSAPP_EMBEDDED_SIGNUP_TITLE')
          "
          :help-text="
            $t('INBOX_MGMT.SETTINGS_POPUP.WHATSAPP_EMBEDDED_SIGNUP_DESCRIPTION')
          "
        >
          <NextButton
            :is-loading="isReconfiguring"
            :disabled="isReconfiguring"
            @click="reconfigureWhatsApp"
          >
            {{ $t('INBOX_MGMT.SETTINGS_POPUP.WHATSAPP_RECONFIGURE_BUTTON') }}
          </NextButton>
        </SettingsFieldSection>
      </template>

      <!-- Manual Setup Section -->
      <template v-else-if="!isEmbeddedSignupWhatsApp">
        <SettingsFieldSection
          :label="$t('INBOX_MGMT.SETTINGS_POPUP.WHATSAPP_WEBHOOK_URL_TITLE')"
          :help-text="
            $t('INBOX_MGMT.SETTINGS_POPUP.WHATSAPP_WEBHOOK_URL_SUBHEADER')
          "
        >
          <woot-code :script="inbox.callback_webhook_url" lang="html" />
          <div class="mt-2">
            <NextButton
              outline
              :is-loading="isRegisteringWebhook"
              @click="registerWebhook"
            >
              {{
                $t('INBOX_MGMT.SETTINGS_POPUP.WHATSAPP_WEBHOOK_REGISTER_BUTTON')
              }}
            </NextButton>
          </div>
        </SettingsFieldSection>
        <SettingsFieldSection
          :label="$t('INBOX_MGMT.SETTINGS_POPUP.WHATSAPP_WEBHOOK_TITLE')"
          :help-text="
            $t('INBOX_MGMT.SETTINGS_POPUP.WHATSAPP_WEBHOOK_SUBHEADER')
          "
        >
          <woot-code :script="inbox.global_webhook_verify_token" />
        </SettingsFieldSection>
        <SettingsFieldSection
          :label="$t('INBOX_MGMT.SETTINGS_POPUP.WHATSAPP_SECTION_TITLE')"
          :help-text="
            $t('INBOX_MGMT.SETTINGS_POPUP.WHATSAPP_SECTION_SUBHEADER')
          "
        >
          <woot-code :script="inbox.provider_config.api_key" />
        </SettingsFieldSection>
        <SettingsFieldSection
          :label="$t('INBOX_MGMT.SETTINGS_POPUP.WHATSAPP_SECTION_UPDATE_TITLE')"
          :help-text="
            $t('INBOX_MGMT.SETTINGS_POPUP.WHATSAPP_SECTION_UPDATE_SUBHEADER')
          "
        >
          <div
            class="flex flex-1 justify-between items-center whatsapp-settings--content"
          >
            <woot-input
              v-model="whatsAppInboxAPIKey"
              type="text"
              class="flex-1 mr-2 [&>input]:!mb-0"
              :placeholder="
                $t(
                  'INBOX_MGMT.SETTINGS_POPUP.WHATSAPP_SECTION_UPDATE_PLACEHOLDER'
                )
              "
            />
            <NextButton
              :disabled="v$.whatsAppInboxAPIKey.$invalid"
              @click="updateWhatsAppInboxAPIKey"
            >
              {{
                $t('INBOX_MGMT.SETTINGS_POPUP.WHATSAPP_SECTION_UPDATE_BUTTON')
              }}
            </NextButton>
          </div>
        </SettingsFieldSection>
        <SettingsFieldSection
          v-if="isManualWhatsAppCloud"
          :label="$t('INBOX_MGMT.SETTINGS_POPUP.WHATSAPP_APP_SECRET_TITLE')"
          :help-text="
            $t('INBOX_MGMT.SETTINGS_POPUP.WHATSAPP_APP_SECRET_SUBHEADER')
          "
        >
          <Banner v-if="isWhatsAppAppSecretMissing" color="amber" class="mb-3">
            {{ $t('INBOX_MGMT.SETTINGS_POPUP.WHATSAPP_APP_SECRET_MISSING') }}
          </Banner>
          <div
            class="flex flex-1 justify-between items-center whatsapp-settings--content"
          >
            <woot-input
              v-model="whatsAppAppSecret"
              type="password"
              autocomplete="off"
              class="flex-1 mr-2 [&>input]:!mb-0"
              :placeholder="
                $t('INBOX_MGMT.SETTINGS_POPUP.WHATSAPP_APP_SECRET_PLACEHOLDER')
              "
            />
            <NextButton
              :disabled="v$.whatsAppAppSecret.$invalid"
              @click="updateWhatsAppAppSecret"
            >
              {{
                $t('INBOX_MGMT.SETTINGS_POPUP.WHATSAPP_SECTION_UPDATE_BUTTON')
              }}
            </NextButton>
          </div>
        </SettingsFieldSection>
      </template>
      <WhatsappBusinessManagementToken
        v-if="
          isOnChatwootCloud &&
          inbox.provider === 'whatsapp_cloud' &&
          isEmbeddedSignupWhatsApp
        "
        :inbox="inbox"
      />
      <SettingsFieldSection
        :label="$t('INBOX_MGMT.SETTINGS_POPUP.WHATSAPP_TEMPLATES_SYNC_TITLE')"
        :help-text="
          $t('INBOX_MGMT.SETTINGS_POPUP.WHATSAPP_TEMPLATES_SYNC_SUBHEADER')
        "
      >
        <NextButton :disabled="isSyncingTemplates" @click="syncTemplates">
          {{ $t('INBOX_MGMT.SETTINGS_POPUP.WHATSAPP_TEMPLATES_SYNC_BUTTON') }}
        </NextButton>
      </SettingsFieldSection>
      <SettingsFieldSection
        :label="
          $t('INBOX_MGMT.SETTINGS_POPUP.WHATSAPP_TEMPLATE_ASSIGNMENT.TITLE')
        "
        :help-text="
          $t('INBOX_MGMT.SETTINGS_POPUP.WHATSAPP_TEMPLATE_ASSIGNMENT.SUBHEADER')
        "
      >
        <div
          v-if="assignedTemplatesForThisInbox.length"
          class="mb-3 space-y-1.5"
        >
          <div
            v-for="template in assignedTemplatesForThisInbox"
            :key="`assigned-${template.name}`"
            class="flex justify-between items-center px-2.5 py-1.5 rounded-lg bg-n-alpha-black2"
          >
            <span class="text-sm">{{ template.name }}</span>
            <NextButton
              faded
              ruby
              sm
              :is-loading="pendingTemplateNames.includes(template.name)"
              @click="unassignTemplateFromInbox(template.name)"
            >
              {{
                $t(
                  'INBOX_MGMT.SETTINGS_POPUP.WHATSAPP_TEMPLATE_ASSIGNMENT.UNASSIGN_BUTTON'
                )
              }}
            </NextButton>
          </div>
        </div>
        <div v-if="unclaimedWhatsappTemplates.length" class="space-y-1.5">
          <div
            v-for="template in unclaimedWhatsappTemplates"
            :key="`unclaimed-${template.name}`"
            class="flex justify-between items-center px-2.5 py-1.5 rounded-lg bg-n-alpha-black2"
          >
            <span class="text-sm">{{ template.name }}</span>
            <NextButton
              outline
              sm
              :is-loading="pendingTemplateNames.includes(template.name)"
              @click="assignTemplateToInbox(template.name)"
            >
              {{
                $t(
                  'INBOX_MGMT.SETTINGS_POPUP.WHATSAPP_TEMPLATE_ASSIGNMENT.ASSIGN_BUTTON'
                )
              }}
            </NextButton>
          </div>
        </div>
        <p
          v-else-if="!assignedTemplatesForThisInbox.length"
          class="text-n-slate-11 text-sm"
        >
          {{
            $t('INBOX_MGMT.SETTINGS_POPUP.WHATSAPP_TEMPLATE_ASSIGNMENT.EMPTY')
          }}
        </p>
      </SettingsFieldSection>
      <SettingsFieldSection
        :label="$t('INBOX_MGMT.SETTINGS_POPUP.WHATSAPP_TEMPLATE_MEDIA.TITLE')"
        :help-text="
          $t('INBOX_MGMT.SETTINGS_POPUP.WHATSAPP_TEMPLATE_MEDIA.SUBHEADER')
        "
      >
        <div
          v-if="templatesWithMediaHeaderForThisInbox.length"
          class="space-y-3"
        >
          <div
            v-for="template in templatesWithMediaHeaderForThisInbox"
            :key="`media-${template.name}`"
            class="p-3 rounded-lg bg-n-alpha-black2"
          >
            <div class="flex justify-between items-center mb-2">
              <span class="text-sm font-medium">{{ template.name }}</span>
              <span class="text-xs text-n-slate-11 uppercase">{{
                getMediaFormat(template)
              }}</span>
            </div>
            <div class="flex flex-wrap gap-2 items-end">
              <NextInput
                v-model="mediaUrlDrafts[template.name]"
                type="url"
                class="flex-1 min-w-[16rem]"
                :placeholder="
                  $t(
                    'INBOX_MGMT.SETTINGS_POPUP.WHATSAPP_TEMPLATE_MEDIA.URL_PLACEHOLDER'
                  )
                "
              />
              <NextInput
                v-if="getMediaFormat(template) === 'DOCUMENT'"
                v-model="mediaNameDrafts[template.name]"
                class="w-48"
                :placeholder="
                  $t(
                    'INBOX_MGMT.SETTINGS_POPUP.WHATSAPP_TEMPLATE_MEDIA.NAME_PLACEHOLDER'
                  )
                "
              />
              <NextButton
                sm
                :is-loading="savingMediaTemplateNames.includes(template.name)"
                @click="saveTemplateMedia(template)"
              >
                {{
                  $t(
                    'INBOX_MGMT.SETTINGS_POPUP.WHATSAPP_TEMPLATE_MEDIA.SAVE_BUTTON'
                  )
                }}
              </NextButton>
            </div>
          </div>
        </div>
        <p v-else class="text-n-slate-11 text-sm">
          {{ $t('INBOX_MGMT.SETTINGS_POPUP.WHATSAPP_TEMPLATE_MEDIA.EMPTY') }}
        </p>
      </SettingsFieldSection>
      <SettingsFieldSection
        :label="$t('INBOX_MGMT.SETTINGS_POPUP.WHATSAPP_ADD_NUMBER_TITLE')"
        :help-text="
          $t('INBOX_MGMT.SETTINGS_POPUP.WHATSAPP_ADD_NUMBER_SUBHEADER')
        "
      >
        <NextButton @click="showAddNumberModal = true">
          {{ $t('INBOX_MGMT.SETTINGS_POPUP.WHATSAPP_ADD_NUMBER_BUTTON') }}
        </NextButton>
      </SettingsFieldSection>
    </div>
    <AddWhatsappNumberModal
      v-if="showAddNumberModal"
      :show="showAddNumberModal"
      :business-account-id="inbox.provider_config.business_account_id"
      :api-key="inbox.provider_config.api_key"
      @close="showAddNumberModal = false"
    />
  </div>
</template>

<style lang="scss" scoped>
.whatsapp-settings--content {
  :deep(input) {
    margin-bottom: 0;
  }
}
</style>
