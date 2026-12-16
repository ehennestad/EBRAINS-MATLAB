function useEnvironment(environment)
%useEnvironment - Select the EBRAINS environment for this MATLAB session
%   ebrains.useEnvironment(ENVIRONMENT) sets the Environment preference
%   until MATLAB closes, leaving the saved value as it is. ENVIRONMENT
%   is a member of ebrains.common.enum.Environment or its name:
%       "prod" - The production environment.
%       "int"  - The integration environment.
%
%   It is the same as
%   ebrains.setpref(Environment=ENVIRONMENT, Scope="temporary"). The help
%   of ebrains.util.Preferences lists what the preference selects. The
%   temporary value takes precedence: an Environment saved with
%   ebrains.setpref has no effect in this session while it is set.
%
%   The token clients keep one login per environment, so a login made in
%   one environment is still there after switching to the other and back.
%
%   A token given through the EBRAINS_TOKEN environment variable is the
%   exception: it is used in every environment, whichever one issued it.
%   With a valid token of "prod" in the variable, requests made in "int"
%   send that token to the "int" servers, and ebrains.login returns
%   without logging in. Run unsetenv("EBRAINS_TOKEN") and ebrains.logout
%   before logging in to another environment.
%
%   Example:
%       ebrains.useEnvironment("int")
%       ebrains.login()
%       ebrains.useEnvironment("prod")
%
%   See also ebrains.setpref, ebrains.util.Preferences, ebrains.login,
%   ebrains.logout, ebrains.common.enum.Environment

    arguments
        environment (1,1) ebrains.common.enum.Environment
    end

    ebrains.setpref(Environment=environment, Scope="temporary")
end
