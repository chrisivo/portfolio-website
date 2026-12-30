export interface ISiteSecrets {
  readonly resendToken: string;
  readonly mailFromAddr: string;
  readonly mailToAddr: string;
  readonly recaptchaSecretKey: string;
}
