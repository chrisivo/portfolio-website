// Puts the stage's permissions boundary on every IAM role the app creates. The deploy role may only create roles that
// carry it (scripts/create-github-deploy-roles.sh), so a deploy without this fails with AccessDenied.
export const applyRoleBoundary = (): void => {
  const account = aws.getCallerIdentityOutput().accountId;
  const boundary = $interpolate`arn:aws:iam::${account}:policy/chrisiveson-boundary-${$app.stage}`;
  $util.runtime.registerStackTransformation((t) => {
    if (t.type !== "aws:iam/role:Role") {
      return undefined;
    }
    return { props: { ...t.props, permissionsBoundary: boundary }, opts: t.opts };
  });
};
