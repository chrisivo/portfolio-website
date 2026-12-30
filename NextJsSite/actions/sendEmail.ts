"use server";

import React from "react";
import { Resend } from "resend";
import { validateString, getErrorMessage } from "@/lib/utils";
import { getSiteSecrets } from "@/lib/site-secrets";
import ContactFormEmail from "@/email/contact-form-email";

const SEND_FAILED = "Your message could not be sent. Please try again later.";

export const sendEmail = async (
  formData: FormData,
  reCaptchaToken: string,
): Promise<{ error?: string }> => {
  const senderEmail = formData.get("senderEmail");
  const message = formData.get("message");

  // simple server-side validation
  if (!validateString(senderEmail, 500)) {
    return { error: "Invalid sender email" };
  }

  if (!validateString(message, 5000)) {
    return { error: "Invalid message" };
  }

  try {
    const secrets = await getSiteSecrets();

    // POST body, so the secret never appears in a URL. Never log it or the token.
    const verification = await fetch(
      "https://www.google.com/recaptcha/api/siteverify",
      {
        method: "POST",
        body: new URLSearchParams({
          secret: secrets.recaptchaSecretKey,
          response: reCaptchaToken,
        }),
      },
    );
    const { success } = (await verification.json()) as { success: boolean };

    if (!success) {
      return { error: "Invalid reCaptcha response" };
    }

    // Resend reports API failures in `error` rather than throwing.
    const { error } = await new Resend(secrets.resendToken).emails.send({
      from: `Contact Form <${secrets.mailFromAddr}>`,
      to: secrets.mailToAddr,
      subject: "Message from contact form",
      replyTo: senderEmail,
      react: React.createElement(ContactFormEmail, { message, senderEmail }),
    });

    if (error) {
      console.error("Resend rejected the message:", error.name);
      return { error: SEND_FAILED };
    }

    return {};
  } catch (error: unknown) {
    console.error("Contact form failed:", getErrorMessage(error));
    return { error: SEND_FAILED };
  }
};
