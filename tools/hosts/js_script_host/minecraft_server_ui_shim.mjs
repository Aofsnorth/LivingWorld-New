/**
 * LivingWorld Bedrock Script API `@minecraft/server-ui` 2.0.0 ESM Shim.
 *
 * Translates `ActionFormData`, `MessageFormData`, and `ModalFormData` calls into
 * ABI v1 `modal_form_request` host actions emitted over the framed IPC stream.
 */

import { getRuntime, serializeMessageText } from "./runtime_bridge.mjs";

export const FormCancelationReason = Object.freeze({
  UserBusy: "UserBusy",
  UserClosed: "UserClosed",
});

export class FormResponse {
  constructor(canceled = true, cancelationReason = FormCancelationReason.UserClosed) {
    this.canceled = Boolean(canceled);
    this.cancelationReason = this.canceled ? cancelationReason : undefined;
  }
}

export class ActionFormResponse extends FormResponse {
  constructor(canceled, cancelationReason, selection) {
    super(canceled, cancelationReason);
    this.selection = this.canceled ? undefined : selection;
  }
}

export class MessageFormResponse extends FormResponse {
  constructor(canceled, cancelationReason, selection) {
    super(canceled, cancelationReason);
    this.selection = this.canceled ? undefined : selection;
  }
}

export class ModalFormResponse extends FormResponse {
  constructor(canceled, cancelationReason, formValues) {
    super(canceled, cancelationReason);
    this.formValues = this.canceled ? undefined : formValues;
  }
}

function playerMeta(player) {
  return {
    player_id: player?.id !== undefined ? String(player.id) : "unknown",
    player_name: player?.name !== undefined ? String(player.name) : String(player?.nameTag ?? player?.id ?? "unknown"),
  };
}

export class ActionFormData {
  constructor() {
    this._title = "";
    this._body = "";
    this._buttons = [];
  }

  title(titleText) {
    this._title = serializeMessageText(titleText);
    return this;
  }

  body(bodyText) {
    this._body = serializeMessageText(bodyText);
    return this;
  }

  button(text, iconPath) {
    this._buttons.push({
      text: serializeMessageText(text),
      icon: iconPath !== undefined && iconPath !== null ? String(iconPath) : undefined,
    });
    return this;
  }

  header(text) {
    this._body = this._body ? `${this._body}\n${serializeMessageText(text)}` : serializeMessageText(text);
    return this;
  }

  label(text) {
    return this.header(text);
  }

  divider() {
    return this.header("---");
  }

  async show(player) {
    const runtime = getRuntime();
    const formId = runtime.nextFormId++;
    const meta = playerMeta(player);
    runtime.emitAction("modal_form_request", {
      form_id: formId,
      form_type: "action",
      ...meta,
      title: this._title,
      body: this._body,
      buttons: this._buttons.map((b) => (b.icon !== undefined ? { text: b.text, icon: b.icon } : { text: b.text })),
    });
    const reply = runtime.consumeFormResponse("action");
    return new ActionFormResponse(
      reply.canceled,
      reply.cancelationReason ?? FormCancelationReason.UserClosed,
      reply.selection,
    );
  }
}

export class MessageFormData {
  constructor() {
    this._title = "";
    this._body = "";
    this._button1 = "";
    this._button2 = "";
  }

  title(titleText) {
    this._title = serializeMessageText(titleText);
    return this;
  }

  body(bodyText) {
    this._body = serializeMessageText(bodyText);
    return this;
  }

  button1(text) {
    this._button1 = serializeMessageText(text);
    return this;
  }

  button2(text) {
    this._button2 = serializeMessageText(text);
    return this;
  }

  async show(player) {
    const runtime = getRuntime();
    const formId = runtime.nextFormId++;
    const meta = playerMeta(player);
    runtime.emitAction("modal_form_request", {
      form_id: formId,
      form_type: "message",
      ...meta,
      title: this._title,
      body: this._body,
      button1: this._button1,
      button2: this._button2,
    });
    const reply = runtime.consumeFormResponse("message");
    return new MessageFormResponse(
      reply.canceled,
      reply.cancelationReason ?? FormCancelationReason.UserClosed,
      reply.selection,
    );
  }
}

export class ModalFormData {
  constructor() {
    this._title = "";
    this._controls = [];
    this._submitButton = undefined;
  }

  title(titleText) {
    this._title = serializeMessageText(titleText);
    return this;
  }

  textField(label, placeholderText, optionsOrDefault) {
    const opts = optionsOrDefault && typeof optionsOrDefault === "object"
      ? optionsOrDefault
      : { defaultValue: optionsOrDefault };
    this._controls.push({
      kind: "textField",
      label: serializeMessageText(label),
      placeholder: serializeMessageText(placeholderText),
      default: opts.defaultValue !== undefined ? serializeMessageText(opts.defaultValue) : "",
    });
    return this;
  }

  toggle(label, optionsOrDefault) {
    const opts = optionsOrDefault && typeof optionsOrDefault === "object"
      ? optionsOrDefault
      : { defaultValue: optionsOrDefault };
    this._controls.push({
      kind: "toggle",
      label: serializeMessageText(label),
      default: Boolean(opts.defaultValue),
    });
    return this;
  }

  slider(label, minimumValue, maximumValue, optionsOrStep, defaultValue) {
    const isObj = optionsOrStep && typeof optionsOrStep === "object";
    const step = isObj ? (Number(optionsOrStep.valueStep) || 1) : (Number(optionsOrStep) || 1);
    const def = isObj
      ? (optionsOrStep.defaultValue !== undefined ? Number(optionsOrStep.defaultValue) : Number(minimumValue))
      : (defaultValue !== undefined ? Number(defaultValue) : Number(minimumValue));
    this._controls.push({
      kind: "slider",
      label: serializeMessageText(label),
      min: Number(minimumValue) || 0,
      max: Number(maximumValue) || 100,
      step,
      default: def,
    });
    return this;
  }

  dropdown(label, items, optionsOrDefault) {
    const opts = optionsOrDefault && typeof optionsOrDefault === "object"
      ? optionsOrDefault
      : { defaultValueIndex: optionsOrDefault };
    this._controls.push({
      kind: "dropdown",
      label: serializeMessageText(label),
      items: Array.isArray(items) ? items.map(serializeMessageText) : [],
      default_index: Math.max(0, Math.floor(Number(opts.defaultValueIndex) || 0)),
    });
    return this;
  }

  header(text) {
    this._controls.push({ kind: "header", text: serializeMessageText(text) });
    return this;
  }

  label(text) {
    this._controls.push({ kind: "label", text: serializeMessageText(text) });
    return this;
  }

  divider() {
    this._controls.push({ kind: "divider" });
    return this;
  }

  submitButton(text) {
    this._submitButton = serializeMessageText(text);
    return this;
  }

  async show(player) {
    const runtime = getRuntime();
    const formId = runtime.nextFormId++;
    const meta = playerMeta(player);
    runtime.emitAction("modal_form_request", {
      form_id: formId,
      form_type: "modal",
      ...meta,
      title: this._title,
      controls: this._controls.map((c) => ({ ...c })),
      submit_button: this._submitButton,
    });
    const reply = runtime.consumeFormResponse("modal");
    return new ModalFormResponse(
      reply.canceled,
      reply.cancelationReason ?? FormCancelationReason.UserClosed,
      reply.formValues,
    );
  }
}

export default {
  ActionFormData,
  MessageFormData,
  ModalFormData,
  ActionFormResponse,
  MessageFormResponse,
  ModalFormResponse,
  FormResponse,
  FormCancelationReason,
};
